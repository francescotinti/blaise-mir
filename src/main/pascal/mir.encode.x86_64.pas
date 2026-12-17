{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.encode.x86_64;

(* The x86-64 assembler: the module's text (AT&T syntax, the subset the IR
  emitter, the data writer and the standard library's assembly routines
  use) to an object (mir.obj).

  It encodes as upstream's assembler does (blaise.assembler.x86_64), so that
  the object can be compared with upstream's byte for byte: one encoding per
  form, the short immediate where one exists, and a branch or a call always
  with a 32-bit displacement -- no instruction changes size, so one walk over
  the text is enough.  A reference to a label is noted and settled at the
  end, when every label is known: within its own section the displacement is
  written in place, otherwise a relocation is left for the linker.

  A form this assembler does not know is an error naming the line, never a
  guess. *)

interface

uses
  SysUtils, Generics.Collections, mir.obj;

type
  EMirAsm = class(Exception);

{ The object for a module's text.  The caller frees it. }
function MirAssemble(const AText: string): TMirObject;

implementation

function _StrToDouble(S: Pointer): Float64; external name '_StrToDouble';

type
  TOpKind = (pkNone, pkReg, pkImm, pkMem, pkRip, pkLabel, pkStar, pkSeg);

  TOp = record
    Kind: TOpKind;
    Reg: Int;          { register number, 0 to 15 }
    Width: Int;        { 8, 16, 32, 64, or 128 for xmm }
    Xmm: Boolean;
    Imm: Int64;        { the immediate, or the displacement of a memory operand }
    Base: Int;         { -1 when there is none }
    Index: Int;
    Scale: Int;
    Sym: string;
    SymDisp: Int64;
    TpOff: Boolean;    { sym@tpoff }
    Seg: Int;          { the prefix of a segment operand }
    Star: Boolean;     { written with a star: the target of an indirect jump }
  end;

  TFixKind = (fxBranch, fxRip, fxAbs32, fxAbs64, fxTpOff, fxDiff32, fxDiff64);

  TFix = record
    Kind: TFixKind;
    Section: TObjSection;
    Offset: Int;
    Sym: string;
    Sym2: string;
    Addend: Int64;
    Tail: Int;         { immediate bytes after the displacement }
    Line: Int;
  end;

const
  { what a mnemonic is }
  mkFixed = 1;
  mkPush = 2;
  mkPop = 3;
  mkCall = 4;
  mkJmp = 5;
  mkJcc = 6;
  mkSet = 7;
  mkMovAbs = 8;
  mkMov = 9;
  mkMovd = 10;
  mkLea = 11;
  mkAlu = 12;
  mkXchg = 13;
  mkImul = 14;
  mkDiv = 15;
  mkIncDec = 16;
  mkNotNeg = 17;
  mkXadd = 18;
  mkShift = 19;
  mkExt = 20;
  mkSse = 21;
  mkBswap = 22;
  mkCrc = 23;
  mkSseImm = 24;
  mkVex = 25;

  { the shapes of the VEX-encoded instructions (the third number of Mn) }
  vxPlain = 0;       { two or three operands }
  vxPermute = 20;    { an immediate and two registers, the destination in the reg field }
  vxExtract = 21;    { an immediate and two registers, the source in the reg field }
  vxToGeneral = 22;  { vmovd, from a vector register to a general one }
  vxNone = 23;       { no operand }

const
  RegQ: array[0..15] of string = ('rax', 'rcx', 'rdx', 'rbx', 'rsp', 'rbp', 'rsi',
    'rdi', 'r8', 'r9', 'r10', 'r11', 'r12', 'r13', 'r14', 'r15');
  RegL: array[0..7] of string = ('eax', 'ecx', 'edx', 'ebx', 'esp', 'ebp', 'esi', 'edi');
  RegW: array[0..7] of string = ('ax', 'cx', 'dx', 'bx', 'sp', 'bp', 'si', 'di');
  RegB: array[0..7] of string = ('al', 'cl', 'dl', 'bl', 'spl', 'bpl', 'sil', 'dil');

type
  TAsm = class
  private
    FObj: TMirObject;
    FSection: TObjSection;
    FPart: TObjPart;       { the section the instruction goes to }
    FBuf: TObjBytes;
    FStart: Int;           { where the instruction starts }
    FTail: Int;
    FLine: Int;
    FRegs: TDictionary<string, Int>;
    FMnem: TDictionary<string, Int>;
    FBare: TDictionary<string, Int>;
    FKind, FA, FB, FC: array of Int;
    FMnemCount: Int;
    FLabelIndex: TDictionary<string, Int>;
    FLabelName: array of string;
    FLabelSec: array of TObjSection;
    FLabelOff: array of Int;
    FLabelCount: Int;
    FGlobals, FWeaks: TDictionary<string, Boolean>;
    FTypes: TDictionary<string, TObjSymKind>;
    FArgs: string;         { the directive being read }
    FAt: Int;
    FData: TObjPart;
    FFixes: array of TFix;
    FFixCount: Int;
    procedure Fault(const AMsg: string);
    procedure Reg(const AName: string; ACode, AWidth: Int);
    procedure Mn(const AName: string; AKind, AA, AB, AC: Int);
    procedure Tables();
    function Num(const S: string; var P: Int): Int64;
    function RegName(const S: string; var P: Int): string;
    procedure Operand(const S: string; var P: Int; out AOp: TOp);
    procedure AddFix(AKind: TFixKind; AOffset: Int; const ASym, ASym2: string;
      AAddend: Int64; ATail: Int);
    procedure Rex(AW: Boolean; AReg: Int; const ARM: TOp; AForce: Boolean);
    procedure RM(AReg: Int; const AOp: TOp);
    function IsVec(const AOp: TOp): Boolean;
    procedure Vex(APrefix, AMap: Int; AL: Boolean; AReg, AVvvv: Int; const ARM: TOp);
    procedure MemBits(AReg, ABase, AIndex, AScale: Int; ADisp: Int64; AWide: Boolean);
    procedure Mem(AReg: Int; const AOp: TOp);
    function IsMem(const AOp: TOp): Boolean;
    procedure Instruction(const AMnem: string; ALock: Boolean; ACount: Int;
      const A, B, C: TOp);
    procedure DataBytes(AVal: Int64; ASize: Int);
    procedure SkipSeparators();
    function Difference(out ALeft, ARight: string): Boolean;
    procedure DataWord(ASize: Int);
    procedure Directive(const ADir, AArgs: string);
    procedure DefineLabel(const AName: string);
    procedure Line(const ALine: string);
    procedure Settle();
  public
    constructor Create;
    destructor Destroy; override;
    function Run(const AText: string): TMirObject;
  end;

function IsDigit(C: Int): Boolean;
begin
  Result := (C >= 48) and (C <= 57);
end;

function IsAlpha(C: Int): Boolean;
begin
  Result := ((C >= 65) and (C <= 90)) or ((C >= 97) and (C <= 122)) or (C = 95);
end;

function IsAlnum(C: Int): Boolean;
begin
  Result := IsAlpha(C) or IsDigit(C);
end;

function IsBlank(C: Int): Boolean;
begin
  Result := (C = 32) or (C = 9);
end;

function HexValue(C: Int): Int;
begin
  if IsDigit(C) then
    Result := C - 48
  else if (C >= 97) and (C <= 102) then
    Result := C - 87
  else if (C >= 65) and (C <= 70) then
    Result := C - 55
  else
    Result := -1;
end;

function Trimmed(const S: string): string;
var
  A, B: Int;
begin
  A := 0;
  B := Length(S);
  while (A < B) and ((S[A] = 32) or (S[A] = 9) or (S[A] = 13)) do
    A := A + 1;
  while (B > A) and ((S[B - 1] = 32) or (S[B - 1] = 9) or (S[B - 1] = 13)) do
    B := B - 1;
  if (A = 0) and (B = Length(S)) then
    Result := S
  else
    Result := Copy(S, A, B - A);
end;

function StartsWith(const S, APrefix: string): Boolean;
begin
  Result := (Length(S) >= Length(APrefix)) and (Copy(S, 0, Length(APrefix)) = APrefix);
end;

function Fits(AVal: Int64; ABits: Int): Boolean;
begin
  Result := (AVal >= -(Int64(1) shl (ABits - 1))) and (AVal <= (Int64(1) shl ABits) - 1);
end;

function Fits8(AVal: Int64): Boolean;
begin
  Result := (AVal >= -128) and (AVal <= 127);
end;

{ a register that takes a prefix to be read as a byte: spl, bpl, sil, dil }
function Low8(ACode: Int): Boolean;
begin
  Result := (ACode >= 4) and (ACode <= 7);
end;

function SingleBits(V: Float32): Int32;
var
  P: ^Int32;
begin
  P := Pointer(@V);
  Result := P^;
end;

function DoubleBits(V: Float64): Int64;
var
  P: ^Int64;
begin
  P := Pointer(@V);
  Result := P^;
end;

constructor TAsm.Create;
begin
  inherited Create();
  FObj := nil;
  FRegs := TDictionary<string, Int>.Create();
  FMnem := TDictionary<string, Int>.Create();
  FBare := TDictionary<string, Int>.Create();
  FLabelIndex := TDictionary<string, Int>.Create();
  FGlobals := TDictionary<string, Boolean>.Create();
  FWeaks := TDictionary<string, Boolean>.Create();
  FTypes := TDictionary<string, TObjSymKind>.Create();
  FMnemCount := 0;
  FLabelCount := 0;
  FFixCount := 0;
  FLine := 0;
  Tables();
end;

destructor TAsm.Destroy;
begin
  SetLength(FFixes, 0);
  SetLength(FLabelName, 0);
  SetLength(FLabelSec, 0);
  SetLength(FLabelOff, 0);
  SetLength(FKind, 0);
  SetLength(FA, 0);
  SetLength(FB, 0);
  SetLength(FC, 0);
  FTypes.Free();
  FWeaks.Free();
  FGlobals.Free();
  FLabelIndex.Free();
  FBare.Free();
  FMnem.Free();
  FRegs.Free();
  inherited Destroy();
end;

procedure TAsm.Fault(const AMsg: string);
begin
  raise EMirAsm.Create('line ' + IntToStr(FLine) + ': ' + AMsg);
end;

procedure TAsm.Reg(const AName: string; ACode, AWidth: Int);
begin
  FRegs.Add(AName, ACode * 1024 + AWidth);
end;

procedure TAsm.Mn(const AName: string; AKind, AA, AB, AC: Int);
begin
  if FMnemCount = Length(FKind) then
  begin
    SetLength(FKind, FMnemCount * 2 + 64);
    SetLength(FA, FMnemCount * 2 + 64);
    SetLength(FB, FMnemCount * 2 + 64);
    SetLength(FC, FMnemCount * 2 + 64);
  end;
  FKind[FMnemCount] := AKind;
  FA[FMnemCount] := AA;
  FB[FMnemCount] := AB;
  FC[FMnemCount] := AC;
  FMnem.Add(AName, FMnemCount);
  FMnemCount := FMnemCount + 1;
end;

procedure TAsm.Tables();
var
  I: Int;
begin
  for I := 0 to 15 do
    Reg(RegQ[I], I, 64);
  for I := 0 to 7 do
  begin
    Reg(RegL[I], I, 32);
    Reg(RegW[I], I, 16);
    Reg(RegB[I], I, 8);
  end;
  for I := 8 to 15 do
  begin
    Reg(RegQ[I] + 'd', I, 32);
    Reg(RegQ[I] + 'w', I, 16);
    Reg(RegQ[I] + 'b', I, 8);
  end;
  for I := 0 to 15 do
    Reg('xmm' + IntToStr(I), I, 128);
  for I := 0 to 15 do
    Reg('ymm' + IntToStr(I), I, 256);

  { a mnemonic written without its size takes it from a register operand (1),
    or is always 64 bits wide (2) }
  FBare.Add('mov', 1);
  FBare.Add('xor', 1);
  FBare.Add('and', 1);
  FBare.Add('or', 1);
  FBare.Add('add', 1);
  FBare.Add('sub', 1);
  FBare.Add('cmp', 1);
  FBare.Add('test', 1);
  FBare.Add('inc', 1);
  FBare.Add('dec', 1);
  FBare.Add('neg', 1);
  FBare.Add('not', 1);
  FBare.Add('imul', 1);
  FBare.Add('shl', 1);
  FBare.Add('shr', 1);
  FBare.Add('lea', 2);
  FBare.Add('push', 2);
  FBare.Add('pop', 2);
  FBare.Add('call', 2);

  { fixed bytes: how many, and the bytes, the first one lowest }
  Mn('ret', mkFixed, 1, $C3, 0);
  Mn('hlt', mkFixed, 1, $F4, 0);
  Mn('leave', mkFixed, 1, $C9, 0);
  Mn('cltd', mkFixed, 1, $99, 0);
  Mn('cqto', mkFixed, 2, $9948, 0);
  Mn('nop', mkFixed, 1, $90, 0);
  Mn('syscall', mkFixed, 2, $050F, 0);
  Mn('cpuid', mkFixed, 2, $A20F, 0);
  Mn('rdtsc', mkFixed, 2, $310F, 0);
  Mn('rdtscp', mkFixed, 3, $F9010F, 0);
  Mn('mfence', mkFixed, 3, $F0AE0F, 0);
  Mn('lfence', mkFixed, 3, $E8AE0F, 0);
  Mn('sfence', mkFixed, 3, $F8AE0F, 0);

  Mn('pushq', mkPush, 0, 0, 0);
  Mn('popq', mkPop, 0, 0, 0);
  Mn('callq', mkCall, 0, 0, 0);
  Mn('jmp', mkJmp, 0, 0, 0);

  Mn('jo', mkJcc, 0, 0, 0);
  Mn('jno', mkJcc, 1, 0, 0);
  Mn('jb', mkJcc, 2, 0, 0);
  Mn('jnae', mkJcc, 2, 0, 0);
  Mn('jc', mkJcc, 2, 0, 0);
  Mn('jae', mkJcc, 3, 0, 0);
  Mn('jnb', mkJcc, 3, 0, 0);
  Mn('jnc', mkJcc, 3, 0, 0);
  Mn('je', mkJcc, 4, 0, 0);
  Mn('jz', mkJcc, 4, 0, 0);
  Mn('jne', mkJcc, 5, 0, 0);
  Mn('jnz', mkJcc, 5, 0, 0);
  Mn('jbe', mkJcc, 6, 0, 0);
  Mn('jna', mkJcc, 6, 0, 0);
  Mn('ja', mkJcc, 7, 0, 0);
  Mn('jnbe', mkJcc, 7, 0, 0);
  Mn('js', mkJcc, 8, 0, 0);
  Mn('jns', mkJcc, 9, 0, 0);
  Mn('jp', mkJcc, 10, 0, 0);
  Mn('jpe', mkJcc, 10, 0, 0);
  Mn('jnp', mkJcc, 11, 0, 0);
  Mn('jpo', mkJcc, 11, 0, 0);
  Mn('jl', mkJcc, 12, 0, 0);
  Mn('jnge', mkJcc, 12, 0, 0);
  Mn('jge', mkJcc, 13, 0, 0);
  Mn('jnl', mkJcc, 13, 0, 0);
  Mn('jle', mkJcc, 14, 0, 0);
  Mn('jng', mkJcc, 14, 0, 0);
  Mn('jg', mkJcc, 15, 0, 0);
  Mn('jnle', mkJcc, 15, 0, 0);

  Mn('seto', mkSet, $90, 0, 0);
  Mn('setno', mkSet, $91, 0, 0);
  Mn('setb', mkSet, $92, 0, 0);
  Mn('setc', mkSet, $92, 0, 0);
  Mn('setnae', mkSet, $92, 0, 0);
  Mn('setae', mkSet, $93, 0, 0);
  Mn('setnc', mkSet, $93, 0, 0);
  Mn('setnb', mkSet, $93, 0, 0);
  Mn('sete', mkSet, $94, 0, 0);
  Mn('setz', mkSet, $94, 0, 0);
  Mn('setne', mkSet, $95, 0, 0);
  Mn('setnz', mkSet, $95, 0, 0);
  Mn('setbe', mkSet, $96, 0, 0);
  Mn('seta', mkSet, $97, 0, 0);
  Mn('sets', mkSet, $98, 0, 0);
  Mn('setns', mkSet, $99, 0, 0);
  Mn('setp', mkSet, $9A, 0, 0);
  Mn('setpe', mkSet, $9A, 0, 0);
  Mn('setnp', mkSet, $9B, 0, 0);
  Mn('setpo', mkSet, $9B, 0, 0);
  Mn('setl', mkSet, $9C, 0, 0);
  Mn('setge', mkSet, $9D, 0, 0);
  Mn('setle', mkSet, $9E, 0, 0);
  Mn('setg', mkSet, $9F, 0, 0);

  Mn('movabsq', mkMovAbs, 0, 0, 0);
  Mn('movq', mkMov, 64, 0, 0);
  Mn('movl', mkMov, 32, 0, 0);
  Mn('movw', mkMov, 16, 0, 0);
  Mn('movb', mkMov, 8, 0, 0);
  Mn('movd', mkMovd, 0, 0, 0);
  Mn('leaq', mkLea, 0, 0, 0);

  { the arithmetic group, and whether it is 64 bits wide; 8 is test }
  Mn('addq', mkAlu, 0, 1, 0);
  Mn('addl', mkAlu, 0, 0, 0);
  Mn('orq', mkAlu, 1, 1, 0);
  Mn('orl', mkAlu, 1, 0, 0);
  Mn('andq', mkAlu, 4, 1, 0);
  Mn('andl', mkAlu, 4, 0, 0);
  Mn('subq', mkAlu, 5, 1, 0);
  Mn('subl', mkAlu, 5, 0, 0);
  Mn('xorq', mkAlu, 6, 1, 0);
  Mn('xorl', mkAlu, 6, 0, 0);
  Mn('cmpq', mkAlu, 7, 1, 0);
  Mn('cmpl', mkAlu, 7, 0, 0);
  Mn('testq', mkAlu, 8, 1, 0);
  Mn('testl', mkAlu, 8, 0, 0);

  Mn('xchgq', mkXchg, 0, 1, 0);
  Mn('xchgl', mkXchg, 0, 0, 0);
  Mn('cmpxchgq', mkXchg, 1, 1, 0);
  Mn('cmpxchgl', mkXchg, 1, 0, 0);
  Mn('imulq', mkImul, 0, 0, 0);
  Mn('idivq', mkDiv, 7, 0, 0);
  Mn('divq', mkDiv, 6, 0, 0);
  Mn('incq', mkIncDec, 0, 1, 0);
  Mn('incl', mkIncDec, 0, 0, 0);
  Mn('decq', mkIncDec, 1, 1, 0);
  Mn('decl', mkIncDec, 1, 0, 0);
  Mn('notq', mkNotNeg, 2, 1, 0);
  Mn('notl', mkNotNeg, 2, 0, 0);
  Mn('negq', mkNotNeg, 3, 1, 0);
  Mn('negl', mkNotNeg, 3, 0, 0);
  Mn('xaddq', mkXadd, 0, 1, 0);
  Mn('xaddl', mkXadd, 0, 0, 0);
  Mn('shlq', mkShift, 4, 1, 0);
  Mn('shll', mkShift, 4, 0, 0);
  Mn('shrq', mkShift, 5, 1, 0);
  Mn('shrl', mkShift, 5, 0, 0);
  Mn('sarq', mkShift, 7, 1, 0);
  Mn('sarl', mkShift, 7, 0, 0);
  Mn('bswapq', mkBswap, 0, 1, 0);
  Mn('bswapl', mkBswap, 0, 0, 0);

  { extension: the opcode after 0F (0 for the one-byte 63), 64 bits wide,
    a byte source }
  Mn('movslq', mkExt, 0, 1, 0);
  Mn('movsbq', mkExt, $BE, 1, 0);
  Mn('movswq', mkExt, $BF, 1, 0);
  Mn('movzbl', mkExt, $B6, 0, 1);
  Mn('movzbq', mkExt, $B6, 1, 1);
  Mn('movzwl', mkExt, $B7, 0, 0);
  Mn('movzwq', mkExt, $B7, 1, 0);

  { SSE: the prefix, the opcode after 0F, and flags: 1 = 64 bits wide,
    2 = a store has the opcode in bits 8 to 15, 4 = register to register
    goes the store way with the opcode in bits 8 to 15, 8 = the opcode is
    in the 0F 38 map }
  Mn('movsd', mkSse, $F2, $10, 2 + $1100);
  Mn('movss', mkSse, $F3, $10, 2 + $1100);
  Mn('movapd', mkSse, $66, $28, 4 + $2900);
  Mn('movaps', mkSse, 0, $28, 4 + $2900);
  Mn('addsd', mkSse, $F2, $58, 0);
  Mn('addss', mkSse, $F3, $58, 0);
  Mn('subsd', mkSse, $F2, $5C, 0);
  Mn('subss', mkSse, $F3, $5C, 0);
  Mn('mulsd', mkSse, $F2, $59, 0);
  Mn('mulss', mkSse, $F3, $59, 0);
  Mn('divsd', mkSse, $F2, $5E, 0);
  Mn('divss', mkSse, $F3, $5E, 0);
  Mn('sqrtsd', mkSse, $F2, $51, 0);
  Mn('sqrtss', mkSse, $F3, $51, 0);
  Mn('ucomisd', mkSse, $66, $2E, 0);
  Mn('ucomiss', mkSse, 0, $2E, 0);
  Mn('xorpd', mkSse, $66, $57, 0);
  Mn('xorps', mkSse, 0, $57, 0);
  Mn('cvtsd2ss', mkSse, $F2, $5A, 0);
  Mn('cvtss2sd', mkSse, $F3, $5A, 0);
  Mn('cvtsi2sdq', mkSse, $F2, $2A, 1);
  Mn('cvtsi2ssq', mkSse, $F3, $2A, 1);
  Mn('cvtsd2si', mkSse, $F2, $2D, 1);
  Mn('cvtss2si', mkSse, $F3, $2D, 1);
  Mn('cvttsd2si', mkSse, $F2, $2C, 1);
  Mn('cvttss2si', mkSse, $F3, $2C, 1);
  Mn('pxor', mkSse, $66, $EF, 0);
  Mn('movdqa', mkSse, $66, $6F, 2 + $7F00);
  Mn('movdqu', mkSse, $F3, $6F, 2 + $7F00);
  Mn('paddb', mkSse, $66, $FC, 0);
  Mn('pcmpgtb', mkSse, $66, $64, 0);
  Mn('pcmpeqb', mkSse, $66, $74, 0);
  Mn('psadbw', mkSse, $66, $F6, 0);
  Mn('pabsb', mkSse, $66, $1C, 8);
  Mn('aesimc', mkSse, $66, $DB, 8);
  Mn('aesenc', mkSse, $66, $DC, 8);
  Mn('aesenclast', mkSse, $66, $DD, 8);
  Mn('aesdec', mkSse, $66, $DE, 8);
  Mn('aesdeclast', mkSse, $66, $DF, 8);

  { with an immediate byte: the prefix, and the opcode bytes after 0F }
  Mn('pclmulqdq', mkSseImm, $66, $443A, 0);
  Mn('pshufd', mkSseImm, $66, $70, 0);

  { CRC-32C: the width of the source }
  Mn('endbr64', mkFixed, 4, $FA1E0FF3, 0);
  { VEX: the prefix, the map and the opcode, the shape (1 to 8 is a shift
    by an immediate, the number less one in the reg field) }
  Mn('vzeroupper', mkVex, 0, $177, vxNone);
  Mn('vpxor', mkVex, $66, $1EF, vxPlain);
  Mn('vpaddb', mkVex, $66, $1FC, vxPlain);
  Mn('vpaddw', mkVex, $66, $1FD, vxPlain);
  Mn('vpaddq', mkVex, $66, $1D4, vxPlain);
  Mn('vpcmpeqb', mkVex, $66, $174, vxPlain);
  Mn('vpcmpgtb', mkVex, $66, $164, vxPlain);
  Mn('vpsadbw', mkVex, $66, $1F6, vxPlain);
  Mn('vpabsb', mkVex, $66, $21C, vxPlain);
  Mn('vmovdqa', mkVex, $66, $16F, vxPlain);
  Mn('vmovdqu', mkVex, $F3, $16F, vxPlain);
  Mn('vpsllw', mkVex, $66, $171, 7);
  Mn('vpsrlw', mkVex, $66, $171, 3);
  Mn('vpshufd', mkVex, $66, $170, vxPermute);
  Mn('vextracti128', mkVex, $66, $339, vxExtract);
  Mn('vmovd', mkVex, $66, $17E, vxToGeneral);
  Mn('crc32b', mkCrc, 8, 0, 0);
  Mn('crc32w', mkCrc, 16, 0, 0);
  Mn('crc32l', mkCrc, 32, 0, 0);
  Mn('crc32q', mkCrc, 64, 0, 0);
end;

{ ---- reading ---- }

function TAsm.Num(const S: string; var P: Int): Int64;
var
  Neg, Hex: Boolean;
  D, From: Int;
begin
  Result := 0;
  Neg := False;
  if (P < Length(S)) and (S[P] = 45) then
  begin
    Neg := True;
    P := P + 1;
  end;
  Hex := (P + 1 < Length(S)) and (S[P] = 48) and (S[P + 1] = 120);
  if Hex then
    P := P + 2;
  From := P;
  while P < Length(S) do
  begin
    if Hex then
      D := HexValue(S[P])
    else if IsDigit(S[P]) then
      D := S[P] - 48
    else
      D := -1;
    if D < 0 then
      Break;
    if Hex then
      Result := Result * 16 + D
    else
      Result := Result * 10 + D;
    P := P + 1;
  end;
  if P = From then
    Fault('a number was expected in: ' + S);
  if Neg then
    Result := -Result;
end;

function TAsm.RegName(const S: string; var P: Int): string;
var
  From: Int;
begin
  From := P;
  while (P < Length(S)) and IsAlnum(S[P]) do
    P := P + 1;
  Result := Copy(S, From, P - From);
end;

procedure TAsm.Operand(const S: string; var P: Int; out AOp: TOp);
var
  Name: string;
  Info, From: Int;
begin
  AOp.Kind := pkNone;
  AOp.Reg := -1;
  AOp.Width := 0;
  AOp.Xmm := False;
  AOp.Imm := 0;
  AOp.Base := -1;
  AOp.Index := -1;
  AOp.Scale := 1;
  AOp.Sym := '';
  AOp.SymDisp := 0;
  AOp.TpOff := False;
  AOp.Seg := 0;
  AOp.Star := False;
  while (P < Length(S)) and IsBlank(S[P]) do
    P := P + 1;
  if P >= Length(S) then
    Exit;

  if S[P] = 42 then
  begin
    { the target of an indirect call or jump }
    P := P + 1;
    if (P < Length(S)) and (S[P] = 37) then
    begin
      P := P + 1;
      Name := RegName(S, P);
      if not FRegs.TryGetValue(Name, Info) then
        Fault('unknown register %' + Name);
      AOp.Kind := pkStar;
      AOp.Reg := Info div 1024;
      AOp.Width := Info mod 1024;
      Exit;
    end;
    Operand(S, P, AOp);
    if not IsMem(AOp) then
      Fault('a star takes a register or a memory operand');
    AOp.Star := True;
    Exit;
  end;

  if S[P] = 36 then
  begin
    P := P + 1;
    AOp.Kind := pkImm;
    AOp.Imm := Num(S, P);
    Exit;
  end;

  if S[P] = 37 then
  begin
    if (P + 3 < Length(S)) and ((S[P + 1] = 102) or (S[P + 1] = 103)) and
       (S[P + 2] = 115) and (S[P + 3] = 58) then
    begin
      { %fs:sym@tpoff, %fs:N, %gs:N }
      if S[P + 1] = 103 then
        AOp.Seg := $65
      else
        AOp.Seg := $64;
      P := P + 4;
      AOp.Kind := pkSeg;
      if (P < Length(S)) and (IsDigit(S[P]) or (S[P] = 45)) then
      begin
        AOp.Imm := Num(S, P);
        Exit;
      end;
      From := P;
      while (P < Length(S)) and (S[P] <> 64) and (S[P] <> 44) and not IsBlank(S[P]) do
        P := P + 1;
      AOp.Sym := Copy(S, From, P - From);
      if AOp.Sym = '' then
        Fault('a segment operand without an address');
      if (P < Length(S)) and (S[P] = 64) then
        while (P < Length(S)) and (S[P] <> 44) and not IsBlank(S[P]) do
          P := P + 1;
      Exit;
    end;
    P := P + 1;
    Name := RegName(S, P);
    if not FRegs.TryGetValue(Name, Info) then
      Fault('unknown register %' + Name);
    AOp.Kind := pkReg;
    AOp.Reg := Info div 1024;
    AOp.Width := Info mod 1024;
    AOp.Xmm := AOp.Width = 128;
    Exit;
  end;

  if (S[P] = 45) or IsDigit(S[P]) or (S[P] = 40) then
  begin
    if S[P] <> 40 then
      AOp.Imm := Num(S, P);
    if (P >= Length(S)) or (S[P] <> 40) then
    begin
      { a bare number is an immediate }
      AOp.Kind := pkImm;
      Exit;
    end;
  end
  else if IsAlpha(S[P]) or (S[P] = 46) then
  begin
    From := P;
    while (P < Length(S)) and (IsAlnum(S[P]) or (S[P] = 46) or (S[P] = 36)) do
      P := P + 1;
    AOp.Sym := Copy(S, From, P - From);
    if (P < Length(S)) and (S[P] = 64) then
    begin
      From := P + 1;
      P := P + 1;
      while (P < Length(S)) and IsAlnum(S[P]) do
        P := P + 1;
      { @tpoff asks for the thread-pointer offset; any other suffix (@PLT)
        only names the relocation a call takes anyway }
      AOp.TpOff := Copy(S, From, P - From) = 'tpoff';
    end;
    while (P < Length(S)) and IsBlank(S[P]) do
      P := P + 1;
    if (P < Length(S)) and (S[P] = 43) then
    begin
      P := P + 1;
      while (P < Length(S)) and IsBlank(S[P]) do
        P := P + 1;
      AOp.SymDisp := Num(S, P);
    end
    else if (P < Length(S)) and (S[P] = 45) then
      AOp.SymDisp := Num(S, P);
    while (P < Length(S)) and IsBlank(S[P]) do
      P := P + 1;
    if (P >= Length(S)) or (S[P] <> 40) then
    begin
      AOp.Kind := pkLabel;
      Exit;
    end;
  end
  else
    Fault('cannot read the operand in: ' + S);

  { ( %base [, %index [, scale]] ) }
  P := P + 1;
  if (P >= Length(S)) or (S[P] <> 37) then
    Fault('a memory operand without a base register: ' + S);
  P := P + 1;
  Name := RegName(S, P);
  if Name = 'rip' then
  begin
    if AOp.Sym = '' then
      Fault('an address relative to the instruction needs a symbol: ' + S);
    AOp.Kind := pkRip;
  end
  else
  begin
    if not FRegs.TryGetValue(Name, Info) then
      Fault('unknown register %' + Name);
    AOp.Kind := pkMem;
    AOp.Base := Info div 1024;
  end;
  if (P < Length(S)) and (S[P] = 44) then
  begin
    if AOp.Kind = pkRip then
      Fault('an index on an address relative to the instruction: ' + S);
    P := P + 1;
    while (P < Length(S)) and IsBlank(S[P]) do
      P := P + 1;
    if (P >= Length(S)) or (S[P] <> 37) then
      Fault('an index register was expected: ' + S);
    P := P + 1;
    Name := RegName(S, P);
    if not FRegs.TryGetValue(Name, Info) then
      Fault('unknown register %' + Name);
    AOp.Index := Info div 1024;
    while (P < Length(S)) and IsBlank(S[P]) do
      P := P + 1;
    if (P < Length(S)) and (S[P] = 44) then
    begin
      P := P + 1;
      while (P < Length(S)) and IsBlank(S[P]) do
        P := P + 1;
      AOp.Scale := Int(Num(S, P));
      if not ((AOp.Scale = 1) or (AOp.Scale = 2) or (AOp.Scale = 4) or (AOp.Scale = 8)) then
        Fault('a scale of 1, 2, 4 or 8 was expected: ' + S);
    end;
  end;
  if (P >= Length(S)) or (S[P] <> 41) then
    Fault('a closing parenthesis was expected: ' + S);
  P := P + 1;
end;

{ ---- writing ---- }

procedure TAsm.AddFix(AKind: TFixKind; AOffset: Int; const ASym, ASym2: string;
  AAddend: Int64; ATail: Int);
var
  F: TFix;
begin
  if FFixCount = Length(FFixes) then
    SetLength(FFixes, FFixCount * 2 + 256);
  F.Kind := AKind;
  F.Section := FSection;
  F.Offset := AOffset;
  F.Sym := ASym;
  F.Sym2 := ASym2;
  F.Addend := AAddend;
  F.Tail := ATail;
  F.Line := FLine;
  FFixes[FFixCount] := F;
  FFixCount := FFixCount + 1;
end;

function TAsm.IsMem(const AOp: TOp): Boolean;
begin
  Result := (AOp.Kind = pkMem) or (AOp.Kind = pkRip) or (AOp.Kind = pkSeg);
end;

{ the REX prefix, when the instruction needs one: for the operand size, for
  a register above 7 in any place, or to read spl..dil as bytes }
procedure TAsm.Rex(AW: Boolean; AReg: Int; const ARM: TOp; AForce: Boolean);
var
  V: Int;
begin
  V := 0;
  if AW then
    V := V or 8;
  if AReg >= 8 then
    V := V or 4;
  if (ARM.Kind = pkReg) or (ARM.Kind = pkStar) then
  begin
    if ARM.Reg >= 8 then
      V := V or 1;
  end
  else
  begin
    if ARM.Index >= 8 then
      V := V or 2;
    if ARM.Base >= 8 then
      V := V or 1;
  end;
  if (V <> 0) or AForce then
    FBuf.Push($40 or V);
end;

function TAsm.IsVec(const AOp: TOp): Boolean;
begin
  Result := (AOp.Kind = pkReg) and ((AOp.Width = 128) or (AOp.Width = 256));
end;

{ The VEX prefix: two bytes when the map is the first one and neither the
  index nor the r/m register is above 7, three otherwise.  AVvvv is the
  register that is read and not written (0 when the form has none). }
procedure TAsm.Vex(APrefix, AMap: Int; AL: Boolean; AReg, AVvvv: Int; const ARM: TOp);
var
  R, X, Bx, PP, V: Int;
begin
  R := 0;
  X := 0;
  Bx := 0;
  if AReg >= 8 then
    R := 1;
  if ARM.Kind = pkReg then
  begin
    if ARM.Reg >= 8 then
      Bx := 1;
  end
  else
  begin
    if ARM.Index >= 8 then
      X := 1;
    if ARM.Base >= 8 then
      Bx := 1;
  end;
  case APrefix of
    $66: PP := 1;
    $F3: PP := 2;
    $F2: PP := 3;
  else
    PP := 0;
  end;
  V := ((15 - (AVvvv and 15)) shl 3) or PP;
  if AL then
    V := V or 4;
  if (AMap = 1) and (X = 0) and (Bx = 0) then
  begin
    FBuf.Push($C5);
    FBuf.Push(((1 - R) shl 7) or V);
  end
  else
  begin
    FBuf.Push($C4);
    FBuf.Push(((1 - R) shl 7) or ((1 - X) shl 6) or ((1 - Bx) shl 5) or (AMap and $1F));
    FBuf.Push(V);
  end;
end;

procedure TAsm.RM(AReg: Int; const AOp: TOp);
begin
  if AOp.Kind = pkReg then
    FBuf.Push($C0 or ((AReg and 7) shl 3) or (AOp.Reg and 7))
  else
    Mem(AReg, AOp);
end;

procedure TAsm.MemBits(AReg, ABase, AIndex, AScale: Int; ADisp: Int64; AWide: Boolean);
var
  Mode, SS, R: Int;
begin
  R := (AReg and 7) shl 3;
  case AScale of
    2: SS := $40;
    4: SS := $80;
    8: SS := $C0;
  else
    SS := 0;
  end;
  if ABase < 0 then
  begin
    FBuf.Push(R or 4);
    if AIndex >= 0 then
      FBuf.Push(SS or ((AIndex and 7) shl 3) or 5)
    else
      FBuf.Push($25);
    FBuf.Push32(ADisp);
    Exit;
  end;
  if AWide then
    Mode := 2
  else if (ADisp = 0) and ((ABase and 7) <> 5) then
    Mode := 0
  else if Fits8(ADisp) then
    Mode := 1
  else
    Mode := 2;
  if (AIndex >= 0) or ((ABase and 7) = 4) then
  begin
    FBuf.Push((Mode shl 6) or R or 4);
    if AIndex >= 0 then
      FBuf.Push(SS or ((AIndex and 7) shl 3) or (ABase and 7))
    else
      FBuf.Push($20 or (ABase and 7));
  end
  else
    FBuf.Push((Mode shl 6) or R or (ABase and 7));
  if Mode = 1 then
    FBuf.Push(ADisp)
  else if Mode = 2 then
    FBuf.Push32(ADisp);
end;

procedure TAsm.Mem(AReg: Int; const AOp: TOp);
begin
  if AOp.Kind = pkSeg then
  begin
    FBuf.InsertAt(FStart, AOp.Seg);
    FBuf.Push(((AReg and 7) shl 3) or 4);
    FBuf.Push($25);
    if AOp.Sym <> '' then
    begin
      AddFix(fxTpOff, FBuf.Count, AOp.Sym, '', 0, 0);
      FBuf.Push32(0);
    end
    else
      FBuf.Push32(AOp.Imm);
  end
  else if (AOp.Kind = pkMem) and AOp.TpOff and (AOp.Sym <> '') then
  begin
    MemBits(AReg, AOp.Base, AOp.Index, AOp.Scale, 0, True);
    AddFix(fxTpOff, FBuf.Count - 4, AOp.Sym, '', AOp.SymDisp, 0);
  end
  else if (AOp.Kind = pkRip) or ((AOp.Kind = pkMem) and (AOp.Sym <> '')) then
  begin
    { a symbol's address is always taken relative to the instruction }
    FBuf.Push(((AReg and 7) shl 3) or 5);
    AddFix(fxRip, FBuf.Count, AOp.Sym, '', AOp.SymDisp, FTail);
    FBuf.Push32(0);
  end
  else if AOp.Kind = pkMem then
    MemBits(AReg, AOp.Base, AOp.Index, AOp.Scale, AOp.Imm, False)
  else
    Fault('a memory operand was expected');
end;

procedure TAsm.Instruction(const AMnem: string; ALock: Boolean; ACount: Int;
  const A, B, C: TOp);
var
  Name: string;
  Id, Kind, PA, PB, PC, Wd, I, Op2: Int;
  W: Boolean;
begin
  Name := AMnem;
  if FBare.TryGetValue(Name, Id) then
  begin
    if Id = 2 then
      Name := Name + 'q'
    else
    begin
      Wd := 0;
      if B.Kind = pkReg then
        Wd := B.Width
      else if A.Kind = pkReg then
        Wd := A.Width;
      if Wd = 32 then
        Name := Name + 'l'
      else if Wd = 16 then
        Name := Name + 'w'
      else if Wd = 8 then
        Name := Name + 'b'
      else
        Name := Name + 'q';
    end;
  end;
  if not FMnem.TryGetValue(Name, Id) then
    Fault('unknown instruction ' + Name);
  Kind := FKind[Id];
  PA := FA[Id];
  PB := FB[Id];
  PC := FC[Id];
  W := PB = 1;

  FPart := FObj.Part(FSection);
  if FPart.NoBits() then
    Fault('an instruction in a section without bytes');
  FBuf := FPart.Data;
  FStart := FBuf.Count;
  FTail := 0;
  if ALock then
    FBuf.Push($F0);

  case Kind of
    mkFixed:
      begin
        if ACount <> 0 then
          Fault(Name + ' takes no operand');
        for I := 0 to PA - 1 do
          FBuf.Push(PB shr (8 * I));
      end;

    mkPush:
      if (ACount = 1) and (A.Kind = pkReg) then
      begin
        if A.Reg >= 8 then
          FBuf.Push($41);
        FBuf.Push($50 + (A.Reg and 7));
      end
      else if (ACount = 1) and (A.Kind = pkImm) then
      begin
        if Fits8(A.Imm) then
        begin
          FBuf.Push($6A);
          FBuf.Push(A.Imm);
        end
        else
        begin
          FBuf.Push($68);
          FBuf.Push32(A.Imm);
        end;
      end
      else if (ACount = 1) and IsMem(A) then
      begin
        Rex(False, 0, A, False);
        FBuf.Push($FF);
        Mem(6, A);
      end
      else
        Fault('pushq: operand');

    mkPop:
      if (ACount = 1) and (A.Kind = pkReg) then
      begin
        if A.Reg >= 8 then
          FBuf.Push($41);
        FBuf.Push($58 + (A.Reg and 7));
      end
      else
        Fault('popq: operand');

    mkCall, mkJmp:
      begin
        if Kind = mkCall then
          Op2 := 2
        else
          Op2 := 4;
        if (ACount = 1) and (A.Kind = pkStar) then
        begin
          if A.Reg >= 8 then
            FBuf.Push($41);
          FBuf.Push($FF);
          FBuf.Push($C0 or (Op2 shl 3) or (A.Reg and 7));
        end
        else if (ACount = 1) and (A.Kind = pkLabel) then
        begin
          if A.SymDisp <> 0 then
            Fault(Name + ': a target with a displacement');
          if Kind = mkCall then
            FBuf.Push($E8)
          else
            FBuf.Push($E9);
          AddFix(fxBranch, FBuf.Count, A.Sym, '', 0, 0);
          FBuf.Push32(0);
        end
        else if (ACount = 1) and IsMem(A) and (A.Star or (Kind = mkCall)) then
        begin
          Rex(False, 0, A, False);
          FBuf.Push($FF);
          Mem(Op2, A);
        end
        else
          Fault(Name + ': operand');
      end;

    mkJcc:
      if (ACount = 1) and (A.Kind = pkLabel) and (A.SymDisp = 0) then
      begin
        FBuf.Push($0F);
        FBuf.Push($80 + PA);
        AddFix(fxBranch, FBuf.Count, A.Sym, '', 0, 0);
        FBuf.Push32(0);
      end
      else
        Fault(Name + ': operand');

    mkSet:
      if (ACount = 1) and (A.Kind = pkReg) and not A.Xmm then
      begin
        if A.Reg >= 8 then
          FBuf.Push($41)
        else if (A.Width = 8) and Low8(A.Reg) then
          FBuf.Push($40);
        FBuf.Push($0F);
        FBuf.Push(PA);
        FBuf.Push($C0 or (A.Reg and 7));
      end
      else
        Fault(Name + ': operand');

    mkMovAbs:
      if (ACount = 2) and (A.Kind = pkImm) and (B.Kind = pkReg) and not B.Xmm then
      begin
        if B.Reg >= 8 then
          FBuf.Push($49)
        else
          FBuf.Push($48);
        FBuf.Push($B8 + (B.Reg and 7));
        FBuf.Push64(A.Imm);
      end
      else
        Fault('movabsq: operands');

    mkMov, mkMovd:
      begin
        if ACount <> 2 then
          Fault(Name + ': operands');
        if A.Xmm or B.Xmm then
        begin
          { between an xmm register and a general one or memory }
          if (Kind = mkMov) and (PA <> 64) then
            Fault(Name + ': operands');
          W := Kind = mkMov;
          FBuf.Push($66);
          if B.Xmm and ((A.Kind = pkReg) and not A.Xmm or IsMem(A)) then
          begin
            Rex(W, B.Reg, A, False);
            FBuf.Push($0F);
            FBuf.Push($6E);
            RM(B.Reg, A);
          end
          else if A.Xmm and ((B.Kind = pkReg) and not B.Xmm or IsMem(B)) then
          begin
            Rex(W, A.Reg, B, False);
            FBuf.Push($0F);
            FBuf.Push($7E);
            RM(A.Reg, B);
          end
          else
            Fault(Name + ': operands');
        end
        else if Kind = mkMovd then
          Fault('movd: operands')
        else
        begin
          W := PA = 64;
          if PA = 16 then
            FBuf.Push($66);
          if PA = 8 then
            Op2 := 0
          else
            Op2 := 1;
          if (A.Kind = pkReg) and ((B.Kind = pkReg) or IsMem(B)) then
          begin
            Rex(W, A.Reg, B, (PA = 8) and (Low8(A.Reg) or ((B.Kind = pkReg) and Low8(B.Reg))));
            FBuf.Push($88 + Op2);
            RM(A.Reg, B);
          end
          else if IsMem(A) and (B.Kind = pkReg) then
          begin
            Rex(W, B.Reg, A, (PA = 8) and Low8(B.Reg));
            FBuf.Push($8A + Op2);
            Mem(B.Reg, A);
          end
          else if (A.Kind = pkImm) and ((B.Kind = pkReg) or IsMem(B)) then
          begin
            Rex(W, 0, B, (PA = 8) and (B.Kind = pkReg) and Low8(B.Reg));
            FBuf.Push($C6 + Op2);
            if PA = 8 then
              FTail := 1
            else if PA = 16 then
              FTail := 2
            else
              FTail := 4;
            RM(0, B);
            if PA = 8 then
              FBuf.Push(A.Imm)
            else if PA = 16 then
              FBuf.Push16(A.Imm)
            else
              FBuf.Push32(A.Imm);
          end
          else
            Fault(Name + ': operands');
        end;
      end;

    mkLea:
      if (ACount = 2) and IsMem(A) and (B.Kind = pkReg) and not B.Xmm then
      begin
        Rex(True, B.Reg, A, False);
        FBuf.Push($8D);
        Mem(B.Reg, A);
      end
      else
        Fault('leaq: operands');

    mkAlu:
      begin
        if ACount <> 2 then
          Fault(Name + ': operands');
        if (A.Kind = pkImm) and (B.Kind = pkReg) then
        begin
          Rex(W, 0, B, False);
          if PA = 8 then
          begin
            if B.Reg = 0 then
              FBuf.Push($A9)
            else
            begin
              FBuf.Push($F7);
              FBuf.Push($C0 or (B.Reg and 7));
            end;
            FBuf.Push32(A.Imm);
          end
          else if Fits8(A.Imm) then
          begin
            FBuf.Push($83);
            FBuf.Push($C0 or (PA shl 3) or (B.Reg and 7));
            FBuf.Push(A.Imm);
          end
          else
          begin
            if B.Reg = 0 then
              FBuf.Push(PA * 8 + 5)
            else
            begin
              FBuf.Push($81);
              FBuf.Push($C0 or (PA shl 3) or (B.Reg and 7));
            end;
            FBuf.Push32(A.Imm);
          end;
        end
        else if (A.Kind = pkReg) and ((B.Kind = pkReg) or IsMem(B)) then
        begin
          Rex(W, A.Reg, B, False);
          if PA = 8 then
            FBuf.Push($85)
          else
            FBuf.Push(PA * 8 + 1);
          RM(A.Reg, B);
        end
        else if IsMem(A) and (B.Kind = pkReg) then
        begin
          Rex(W, B.Reg, A, False);
          if PA = 8 then
            FBuf.Push($85)
          else
            FBuf.Push(PA * 8 + 3);
          Mem(B.Reg, A);
        end
        else if (A.Kind = pkImm) and IsMem(B) then
        begin
          Rex(W, 0, B, False);
          if PA = 8 then
          begin
            FBuf.Push($F7);
            FTail := 4;
            Mem(0, B);
            FBuf.Push32(A.Imm);
          end
          else if Fits8(A.Imm) then
          begin
            FBuf.Push($83);
            FTail := 1;
            Mem(PA, B);
            FBuf.Push(A.Imm);
          end
          else
          begin
            FBuf.Push($81);
            FTail := 4;
            Mem(PA, B);
            FBuf.Push32(A.Imm);
          end;
        end
        else
          Fault(Name + ': operands');
      end;

    mkXchg, mkXadd:
      if (ACount = 2) and (A.Kind = pkReg) and ((B.Kind = pkReg) or IsMem(B)) then
      begin
        Rex(W, A.Reg, B, False);
        if Kind = mkXadd then
        begin
          FBuf.Push($0F);
          FBuf.Push($C1);
        end
        else if PA = 1 then
        begin
          FBuf.Push($0F);
          FBuf.Push($B1);
        end
        else
          FBuf.Push($87);
        RM(A.Reg, B);
      end
      else
        Fault(Name + ': operands');

    mkImul:
      if (ACount = 1) and (A.Kind = pkReg) then
      begin
        Rex(True, 0, A, False);
        FBuf.Push($F7);
        FBuf.Push($E8 or (A.Reg and 7));
      end
      else if (ACount = 2) and ((A.Kind = pkReg) or IsMem(A)) and (B.Kind = pkReg) then
      begin
        Rex(True, B.Reg, A, False);
        FBuf.Push($0F);
        FBuf.Push($AF);
        RM(B.Reg, A);
      end
      else if (ACount >= 2) and (A.Kind = pkImm) and (B.Kind = pkReg) and
              ((ACount = 2) or ((C.Kind = pkReg) and (C.Reg = B.Reg))) then
      begin
        { the product goes back to the register it came from }
        Rex(True, B.Reg, B, False);
        if Fits8(A.Imm) then
        begin
          FBuf.Push($6B);
          FBuf.Push($C0 or ((B.Reg and 7) shl 3) or (B.Reg and 7));
          FBuf.Push(A.Imm);
        end
        else
        begin
          FBuf.Push($69);
          FBuf.Push($C0 or ((B.Reg and 7) shl 3) or (B.Reg and 7));
          FBuf.Push32(A.Imm);
        end;
      end
      else
        Fault('imulq: operands');

    mkDiv, mkNotNeg:
      if (ACount = 1) and (A.Kind = pkReg) then
      begin
        Rex((Kind = mkDiv) or W, 0, A, False);
        FBuf.Push($F7);
        FBuf.Push($C0 or (PA shl 3) or (A.Reg and 7));
      end
      else
        Fault(Name + ': operand');

    mkIncDec:
      if (ACount = 1) and ((A.Kind = pkReg) or IsMem(A)) then
      begin
        Rex(W, 0, A, False);
        FBuf.Push($FF);
        RM(PA, A);
      end
      else
        Fault(Name + ': operand');

    mkShift:
      if (ACount = 2) and (A.Kind = pkImm) and (B.Kind = pkReg) then
      begin
        Rex(W, 0, B, False);
        if A.Imm = 1 then
        begin
          FBuf.Push($D1);
          FBuf.Push($C0 or (PA shl 3) or (B.Reg and 7));
        end
        else
        begin
          FBuf.Push($C1);
          FBuf.Push($C0 or (PA shl 3) or (B.Reg and 7));
          FBuf.Push(A.Imm);
        end;
      end
      else if (ACount = 2) and (A.Kind = pkReg) and (A.Reg = 1) and (A.Width = 8) and
              (B.Kind = pkReg) then
      begin
        Rex(W, 0, B, False);
        FBuf.Push($D3);
        FBuf.Push($C0 or (PA shl 3) or (B.Reg and 7));
      end
      else
        Fault(Name + ': operands');

    mkBswap:
      if (ACount = 1) and (A.Kind = pkReg) and not A.Xmm then
      begin
        Rex(W, 0, A, False);
        FBuf.Push($0F);
        FBuf.Push($C8 + (A.Reg and 7));
      end
      else
        Fault(Name + ': operand');

    mkExt:
      if (ACount = 2) and ((A.Kind = pkReg) or IsMem(A)) and (B.Kind = pkReg) then
      begin
        Rex(W, B.Reg, A, (PC = 1) and (A.Kind = pkReg) and Low8(A.Reg));
        if PA = 0 then
          FBuf.Push($63)
        else
        begin
          FBuf.Push($0F);
          FBuf.Push(PA);
        end;
        RM(B.Reg, A);
      end
      else
        Fault(Name + ': operands');

    mkSse:
      begin
        if ACount <> 2 then
          Fault(Name + ': operands');
        W := (PC and 1) <> 0;
        if PA > 0 then
          FBuf.Push(PA);
        if (A.Kind = pkReg) and IsMem(B) then
        begin
          { to memory }
          Rex(W, A.Reg, B, False);
          FBuf.Push($0F);
          if (PC and 8) <> 0 then
            FBuf.Push($38);
          if (PC and 2) <> 0 then
            FBuf.Push(PC shr 8)
          else
            FBuf.Push(PB);
          Mem(A.Reg, B);
        end
        else if (A.Kind = pkReg) and (B.Kind = pkReg) and ((PC and 4) <> 0) then
        begin
          Rex(W, A.Reg, B, False);
          FBuf.Push($0F);
          FBuf.Push(PC shr 8);
          RM(A.Reg, B);
        end
        else if ((A.Kind = pkReg) or IsMem(A)) and (B.Kind = pkReg) then
        begin
          Rex(W, B.Reg, A, False);
          FBuf.Push($0F);
          if (PC and 8) <> 0 then
            FBuf.Push($38);
          FBuf.Push(PB);
          RM(B.Reg, A);
        end
        else
          Fault(Name + ': operands');
      end;

    mkSseImm:
      if (ACount = 3) and (A.Kind = pkImm) and (B.Kind = pkReg) and B.Xmm and
         (C.Kind = pkReg) and C.Xmm then
      begin
        FBuf.Push(PA);
        Rex(False, C.Reg, B, False);
        FBuf.Push($0F);
        FBuf.Push(PB);
        if PB > $FF then
          FBuf.Push(PB shr 8);
        RM(C.Reg, B);
        FBuf.Push(A.Imm);
      end
      else
        Fault(Name + ': operands');

    mkVex:
      begin
        { the 256-bit form when the last vector register written is a ymm }
        W := False;
        if (C.Kind = pkReg) and (C.Width = 256) then
          W := True
        else if (C.Kind = pkReg) and (C.Width = 128) then
          W := False
        else if (B.Kind = pkReg) and (B.Width = 256) then
          W := True
        else if (A.Kind = pkReg) and (A.Width = 256) then
          W := True;
        if PC = vxNone then
        begin
          if ACount <> 0 then
            Fault(Name + ' takes no operand');
          FBuf.Push($C5);
          FBuf.Push($F8);
          FBuf.Push(PB and $FF);
        end
        else if PC = vxToGeneral then
        begin
          if (ACount <> 2) or (A.Kind <> pkReg) or (A.Width <> 128) or (B.Kind <> pkReg) or
             (B.Width <> 32) then
            Fault(Name + ': from an xmm register to a 32-bit one');
          Vex(PA, PB shr 8, False, A.Reg, 0, B);
          FBuf.Push(PB and $FF);
          RM(A.Reg, B);
        end
        else if (PC >= 1) and (PC <= 8) then
        begin
          if (ACount <> 3) or (A.Kind <> pkImm) or not IsVec(B) or not IsVec(C) then
            Fault(Name + ': an immediate and two vector registers');
          Vex(PA, PB shr 8, W, PC - 1, C.Reg, B);
          FBuf.Push(PB and $FF);
          RM(PC - 1, B);
          FBuf.Push(A.Imm);
        end
        else if PC = vxPermute then
        begin
          if (ACount <> 3) or (A.Kind <> pkImm) or not IsVec(B) or not IsVec(C) then
            Fault(Name + ': an immediate and two vector registers');
          Vex(PA, PB shr 8, W, C.Reg, 0, B);
          FBuf.Push(PB and $FF);
          RM(C.Reg, B);
          FBuf.Push(A.Imm);
        end
        else if PC = vxExtract then
        begin
          if (ACount <> 3) or (A.Kind <> pkImm) or not IsVec(B) or not IsVec(C) then
            Fault(Name + ': an immediate and two vector registers');
          Vex(PA, PB shr 8, True, B.Reg, 0, C);
          FBuf.Push(PB and $FF);
          RM(B.Reg, C);
          FBuf.Push(A.Imm);
        end
        else if ACount = 2 then
        begin
          if not IsVec(B) or not (IsVec(A) or IsMem(A)) then
            Fault(Name + ': a vector register or memory, then a vector register');
          Vex(PA, PB shr 8, W, B.Reg, 0, A);
          FBuf.Push(PB and $FF);
          RM(B.Reg, A);
        end
        else if ACount = 3 then
        begin
          if not IsVec(B) or not IsVec(C) or not (IsVec(A) or IsMem(A)) then
            Fault(Name + ': a vector register or memory, then two vector registers');
          Vex(PA, PB shr 8, W, C.Reg, B.Reg, A);
          FBuf.Push(PB and $FF);
          RM(C.Reg, A);
        end
        else
          Fault(Name + ': operands');
      end;

    mkCrc:
      begin
        if (ACount <> 2) or (B.Kind <> pkReg) or B.Xmm or
           not ((B.Width = 32) or (B.Width = 64)) then
          Fault(Name + ': the destination is a 32- or 64-bit register');
        if ((PA = 64) and (B.Width <> 64)) or
           (((PA = 16) or (PA = 32)) and (B.Width <> 32)) then
          Fault(Name + ': the destination does not match the source width');
        if A.Kind = pkReg then
        begin
          if A.Xmm or (A.Width <> PA) then
            Fault(Name + ': the source register does not match the suffix');
        end
        else if not IsMem(A) then
          Fault(Name + ': the source is a register or memory');
        if PA = 16 then
          FBuf.Push($66);
        FBuf.Push($F2);
        Rex(B.Width = 64, B.Reg, A, (PA = 8) and (A.Kind = pkReg) and Low8(A.Reg));
        FBuf.Push($0F);
        FBuf.Push($38);
        if PA = 8 then
          FBuf.Push($F0)
        else
          FBuf.Push($F1);
        RM(B.Reg, A);
      end;
  else
    Fault('unknown instruction ' + Name);
  end;
end;

{ ---- directives ---- }

procedure TAsm.DataBytes(AVal: Int64; ASize: Int);
var
  K: Int;
begin
  if FData.NoBits() then
    Fault('data in a section without bytes');
  for K := 0 to ASize - 1 do
    FData.Data.Push(AVal shr (8 * K));
end;

procedure TAsm.SkipSeparators();
begin
  while (FAt < Length(FArgs)) and (IsBlank(FArgs[FAt]) or (FArgs[FAt] = 44)) do
    FAt := FAt + 1;
end;

{ "A - B", two labels: a constant once both are placed }
function TAsm.Difference(out ALeft, ARight: string): Boolean;
var
  K: Int;
begin
  Result := False;
  ALeft := '';
  ARight := '';
  K := 1;
  while K + 2 < Length(FArgs) do
  begin
    if (FArgs[K] = 32) and (FArgs[K + 1] = 45) and (FArgs[K + 2] = 32) then
      Break;
    K := K + 1;
  end;
  if K + 2 >= Length(FArgs) then
    Exit;
  ALeft := Trimmed(Copy(FArgs, 0, K));
  ARight := Trimmed(Copy(FArgs, K + 3, Length(FArgs) - K - 3));
  if (ALeft = '') or (ARight = '') then
    Exit;
  Result := not IsDigit(ALeft[0]) and not IsDigit(ARight[0]);
end;

procedure TAsm.DataWord(ASize: Int);
var
  L, R: string;
  Op: TOp;
  P: Int;
begin
  if Difference(L, R) then
  begin
    if ASize = 4 then
      AddFix(fxDiff32, FData.Offset(), L, R, 0, 0)
    else
      AddFix(fxDiff64, FData.Offset(), L, R, 0, 0);
    DataBytes(0, ASize);
    Exit;
  end;
  P := 0;
  Operand(FArgs, P, Op);
  while (P < Length(FArgs)) and IsBlank(FArgs[P]) do
    P := P + 1;
  if P < Length(FArgs) then
    Fault('cannot read the value: ' + FArgs);
  if (Op.Kind = pkLabel) and not Op.TpOff then
  begin
    { an address the linker fills in }
    if ASize = 4 then
      AddFix(fxAbs32, FData.Offset(), Op.Sym, '', Op.SymDisp, 0)
    else
      AddFix(fxAbs64, FData.Offset(), Op.Sym, '', Op.SymDisp, 0);
    DataBytes(0, ASize);
  end
  else if Op.Kind = pkImm then
  begin
    if (ASize = 4) and not Fits(Op.Imm, 32) then
      Fault('.long value out of range: ' + FArgs);
    DataBytes(Op.Imm, ASize);
  end
  else
    Fault('cannot read the value: ' + FArgs);
end;

procedure TAsm.Directive(const ADir, AArgs: string);
var
  Dir, Name, Kind: string;
  P, I, N, C, D, Count, Size: Int;
  V: Int64;
  Part: TObjPart;
  Known: Boolean;
begin
  Dir := ADir;
  if Dir = '.2byte' then
    Dir := '.word'
  else if (Dir = '.4byte') or (Dir = '.int') then
    Dir := '.long'
  else if Dir = '.8byte' then
    Dir := '.quad';

  if Dir = '.text' then
  begin
    FSection := osText;
    Exit;
  end;
  if Dir = '.data' then
  begin
    FSection := osData;
    Exit;
  end;
  if Dir = '.section' then
  begin
    { every object says its stack is not executable: a .note.GNU-stack
      line switches to nothing }
    Known := StartsWith(AArgs, '.note.GNU-stack');
    if StartsWith(AArgs, '.rodata') then
      FSection := osRodata
    else if StartsWith(AArgs, '.tbss') then
      FSection := osTbss
    else if StartsWith(AArgs, '.tdata') then
      FSection := osTdata
    else if Known then
      Known := True
    else if StartsWith(AArgs, '.data') then
      FSection := osData
    else if StartsWith(AArgs, '.bss') then
      FSection := osBss
    else if StartsWith(AArgs, 'blaise_unwind') then
      FSection := osUnwind
    else if StartsWith(AArgs, '.blaise.imports') then
      FSection := osImports
    else if StartsWith(AArgs, '.opdf') then
      FSection := osOpdf
    else
      Fault('unknown section: ' + AArgs);
    Exit;
  end;
  if Dir = '.globl' then
  begin
    if not FGlobals.ContainsKey(AArgs) then
      FGlobals.Add(AArgs, True);
    Exit;
  end;
  if Dir = '.weak' then
  begin
    if not FWeaks.ContainsKey(AArgs) then
      FWeaks.Add(AArgs, True);
    Exit;
  end;
  if Dir = '.type' then
  begin
    P := 0;
    while (P < Length(AArgs)) and (AArgs[P] <> 44) do
      P := P + 1;
    if P >= Length(AArgs) then
      Fault('.type: a symbol and a type were expected');
    Name := Trimmed(Copy(AArgs, 0, P));
    Kind := Trimmed(Copy(AArgs, P + 1, Length(AArgs) - P - 1));
    if FTypes.ContainsKey(Name) then
      Exit;
    if Kind = '@function' then
      FTypes.Add(Name, okFunc)
    else if Kind = '@object' then
      FTypes.Add(Name, okObject)
    else if Kind = '@tls_object' then
      FTypes.Add(Name, okTls);
    Exit;
  end;
  if (Dir = '.file') or (Dir = '.size') or (Dir = '.ident') then
    Exit;

  Part := FObj.Part(FSection);
  FData := Part;
  FArgs := AArgs;
  FAt := 0;
  if (Dir = '.balign') or (Dir = '.p2align') then
  begin
    P := 0;
    V := Num(AArgs, P);
    if Dir = '.p2align' then
      V := Int64(1) shl Int(V);
    Part.AlignTo(Int(V));
    Exit;
  end;
  if Dir = '.skip' then
  begin
    P := 0;
    Part.Skip(Int(Num(AArgs, P)));
    Exit;
  end;
  if (Dir = '.byte') or (Dir = '.word') then
  begin
    if Dir = '.byte' then
      Size := 1
    else
      Size := 2;
    SkipSeparators();
    while FAt < Length(AArgs) do
    begin
      V := Num(AArgs, FAt);
      if not Fits(V, Size * 8) then
        Fault(Dir + ' value out of range: ' + IntToStr(V));
      DataBytes(V, Size);
      SkipSeparators();
    end;
    Exit;
  end;
  if Dir = '.fill' then
  begin
    SkipSeparators();
    Count := Int(Num(AArgs, FAt));
    Size := 1;
    V := 0;
    SkipSeparators();
    if FAt < Length(AArgs) then
    begin
      Size := Int(Num(AArgs, FAt));
      SkipSeparators();
      if FAt < Length(AArgs) then
        V := Num(AArgs, FAt) and $FFFFFFFF;
    end;
    for I := 0 to Count - 1 do
      DataBytes(V, Size);
    Exit;
  end;
  if Dir = '.long' then
  begin
    DataWord(4);
    Exit;
  end;
  if Dir = '.quad' then
  begin
    DataWord(8);
    Exit;
  end;
  if Dir = '.double' then
  begin
    DataBytes(DoubleBits(_StrToDouble(PChar(AArgs))), 8);
    Exit;
  end;
  if Dir = '.float' then
  begin
    DataBytes(SingleBits(Float32(_StrToDouble(PChar(AArgs)))), 4);
    Exit;
  end;
  if Dir = '.ascii' then
  begin
    if Part.NoBits() then
      Fault('data in a section without bytes');
    P := 0;
    while (P < Length(AArgs)) and (AArgs[P] <> 34) do
      P := P + 1;
    if P >= Length(AArgs) then
      Fault('.ascii: a quoted string was expected');
    I := P + 1;
    N := Length(AArgs);
    while I < N do
    begin
      C := AArgs[I];
      if C = 34 then
        Break;
      if C <> 92 then
      begin
        Part.Data.Push(C);
        I := I + 1;
        Continue;
      end;
      I := I + 1;
      if I >= N then
        Break;
      C := AArgs[I];
      if C = 110 then
        Part.Data.Push(10)
      else if C = 116 then
        Part.Data.Push(9)
      else if C = 114 then
        Part.Data.Push(13)
      else if (C = 120) or (C = 88) then
      begin
        { one or two hexadecimal digits }
        D := 0;
        if (I + 1 < N) and (HexValue(AArgs[I + 1]) >= 0) then
        begin
          I := I + 1;
          D := HexValue(AArgs[I]);
          if (I + 1 < N) and (HexValue(AArgs[I + 1]) >= 0) then
          begin
            I := I + 1;
            D := D * 16 + HexValue(AArgs[I]);
          end;
        end;
        Part.Data.Push(D);
      end
      else if IsDigit(C) then
      begin
        { up to three digits, read as octal }
        D := C - 48;
        if (I + 1 < N) and IsDigit(AArgs[I + 1]) then
        begin
          I := I + 1;
          D := D * 8 + (AArgs[I] - 48);
          if (I + 1 < N) and IsDigit(AArgs[I + 1]) then
          begin
            I := I + 1;
            D := D * 8 + (AArgs[I] - 48);
          end;
        end;
        Part.Data.Push(D);
      end
      else
        Part.Data.Push(C);
      I := I + 1;
    end;
    Exit;
  end;
  Fault('unknown directive ' + Dir);
end;

{ ---- lines ---- }

procedure TAsm.DefineLabel(const AName: string);
var
  Part: TObjPart;
begin
  if FLabelIndex.ContainsKey(AName) then
    Fault('label defined twice: ' + AName);
  Part := FObj.Part(FSection);
  if FLabelCount = Length(FLabelName) then
  begin
    SetLength(FLabelName, FLabelCount * 2 + 256);
    SetLength(FLabelSec, FLabelCount * 2 + 256);
    SetLength(FLabelOff, FLabelCount * 2 + 256);
  end;
  FLabelName[FLabelCount] := AName;
  FLabelSec[FLabelCount] := FSection;
  FLabelOff[FLabelCount] := Part.Offset();
  FLabelIndex.Add(AName, FLabelCount);
  FLabelCount := FLabelCount + 1;
end;

{ a line without its comments: braces and a trailing #, neither inside a
  quoted string }
function Uncommented(const ALine: string): string;
var
  P, Q, N: Int;
  S: string;
  Plain: Boolean;
begin
  N := Length(ALine);
  Plain := True;
  for P := 0 to N - 1 do
    if (ALine[P] = 35) or (ALine[P] = 123) then
    begin
      Plain := False;
      Break;
    end;
  if Plain then
  begin
    Result := Trimmed(ALine);
    Exit;
  end;
  S := Trimmed(ALine);
  if (Length(S) > 0) and (S[0] = 35) then
  begin
    Result := '';
    Exit;
  end;
  P := 0;
  while P < Length(S) do
  begin
    if S[P] = 34 then
    begin
      P := P + 1;
      while P < Length(S) do
      begin
        if S[P] = 92 then
          P := P + 2
        else if S[P] = 34 then
        begin
          P := P + 1;
          Break;
        end
        else
          P := P + 1;
      end;
    end
    else if S[P] = 123 then
    begin
      Q := P + 1;
      while (Q < Length(S)) and (S[Q] <> 125) do
        Q := Q + 1;
      if Q < Length(S) then
        S := Copy(S, 0, P) + ' ' + Copy(S, Q + 1, Length(S))
      else
        S := Copy(S, 0, P);
    end
    else
      P := P + 1;
  end;
  S := Trimmed(S);
  P := 0;
  while P < Length(S) do
  begin
    if S[P] = 34 then
    begin
      P := P + 1;
      while P < Length(S) do
      begin
        if S[P] = 92 then
          P := P + 2
        else if S[P] = 34 then
        begin
          P := P + 1;
          Break;
        end
        else
          P := P + 1;
      end;
    end
    else if S[P] = 35 then
    begin
      S := Trimmed(Copy(S, 0, P));
      Break;
    end
    else
      P := P + 1;
  end;
  Result := S;
end;

procedure TAsm.Line(const ALine: string);
var
  S, Mnem: string;
  P, From, Count: Int;
  Lock: Boolean;
  A, B, C: TOp;
begin
  S := Uncommented(ALine);
  if Length(S) = 0 then
    Exit;
  if (Length(S) > 1) and (S[Length(S) - 1] = 58) then
  begin
    DefineLabel(Copy(S, 0, Length(S) - 1));
    Exit;
  end;
  if S[0] = 46 then
  begin
    P := 1;
    while (P < Length(S)) and (IsAlnum(S[P]) or (S[P] = 45)) do
      P := P + 1;
    From := P;
    while (P < Length(S)) and IsBlank(S[P]) do
      P := P + 1;
    Directive(Copy(S, 0, From), Trimmed(Copy(S, P, Length(S) - P)));
    Exit;
  end;

  P := 0;
  while (P < Length(S)) and IsAlnum(S[P]) do
    P := P + 1;
  Mnem := Copy(S, 0, P);
  Lock := Mnem = 'lock';
  if Lock then
  begin
    while (P < Length(S)) and IsBlank(S[P]) do
      P := P + 1;
    From := P;
    while (P < Length(S)) and IsAlnum(S[P]) do
      P := P + 1;
    Mnem := Copy(S, From, P - From);
  end;
  if Mnem = '' then
    Fault('cannot read: ' + S);
  Count := 0;
  A.Kind := pkNone;
  B.Kind := pkNone;
  C.Kind := pkNone;
  Operand(S, P, A);
  if A.Kind <> pkNone then
  begin
    Count := 1;
    while (P < Length(S)) and IsBlank(S[P]) do
      P := P + 1;
    if (P < Length(S)) and (S[P] = 44) then
    begin
      P := P + 1;
      Operand(S, P, B);
      if B.Kind = pkNone then
        Fault('an operand was expected after the comma: ' + S);
      Count := 2;
      while (P < Length(S)) and IsBlank(S[P]) do
        P := P + 1;
      if (P < Length(S)) and (S[P] = 44) then
      begin
        P := P + 1;
        Operand(S, P, C);
        if C.Kind = pkNone then
          Fault('an operand was expected after the comma: ' + S);
        Count := 3;
      end;
    end;
  end;
  while (P < Length(S)) and IsBlank(S[P]) do
    P := P + 1;
  if P < Length(S) then
    Fault('cannot read the end of: ' + S);
  Instruction(Mnem, Lock, Count, A, B, C);
end;

{ every label is placed: write the displacements that stay within a section,
  leave the others to the linker, and list the symbols }
procedure TAsm.Settle();
var
  I, L, L2, Sym: Int;
  Kind: TObjSymKind;
  Bind: TObjBind;
  F: TFix;
  V: Int64;
  Part: TObjPart;
  Here: Boolean;
begin
  FObj.Define('', osText, 0, obLocal, okSection);
  FObj.Define('.data', osData, 0, obLocal, okSection);
  FObj.Define('.rodata', osRodata, 0, obLocal, okSection);
  for I := 0 to FLabelCount - 1 do
  begin
    if FGlobals.ContainsKey(FLabelName[I]) then
      Bind := obGlobal
    else if FWeaks.ContainsKey(FLabelName[I]) then
      Bind := obWeak
    else
      Bind := obLocal;
    if not FTypes.TryGetValue(FLabelName[I], Kind) then
    begin
      if (FLabelSec[I] = osTbss) or (FLabelSec[I] = osTdata) then
        Kind := okTls
      else
        Kind := okNone;
    end;
    FObj.Define(FLabelName[I], FLabelSec[I], FLabelOff[I], Bind, Kind);
  end;

  for I := 0 to FFixCount - 1 do
  begin
    F := FFixes[I];
    FLine := F.Line;
    Part := FObj.Part(F.Section);
    if (F.Kind = fxDiff32) or (F.Kind = fxDiff64) then
    begin
      if not (FLabelIndex.TryGetValue(F.Sym, L) and FLabelIndex.TryGetValue(F.Sym2, L2)) then
        Fault('a difference needs two labels of this module: ' + F.Sym + ' - ' + F.Sym2);
      if FLabelSec[L] <> FLabelSec[L2] then
        Fault('a difference across sections is not a constant: ' + F.Sym + ' - ' + F.Sym2);
      V := Int64(FLabelOff[L]) - Int64(FLabelOff[L2]);
      if (F.Kind = fxDiff32) and not Fits(V, 32) then
        Fault('a difference out of range: ' + F.Sym + ' - ' + F.Sym2);
      Part.Data.Patch32(F.Offset, V and $FFFFFFFF);
      if F.Kind = fxDiff64 then
        Part.Data.Patch32(F.Offset + 4, (V shr 32) and $FFFFFFFF);
      Continue;
    end;
    Here := (F.Sym <> '') and FLabelIndex.TryGetValue(F.Sym, L);
    if Here then
      Here := FLabelSec[L] = F.Section;
    if Here and ((F.Kind = fxBranch) or (F.Kind = fxRip)) then
    begin
      V := Int64(FLabelOff[L]) + F.Addend - Int64(F.Offset + 4 + F.Tail);
      if (V < -2147483648) or (V > 2147483647) then
        Fault('displacement out of range to ' + F.Sym);
      Part.Data.Patch32(F.Offset, V);
      Continue;
    end;
    Sym := FObj.Find(F.Sym);
    if Sym < 0 then
      Sym := FObj.Extern(F.Sym);
    if F.Kind = fxBranch then
      FObj.Reloc(F.Section, F.Offset, Sym, orPLT32, -4)
    else if F.Kind = fxRip then
      FObj.Reloc(F.Section, F.Offset, Sym, orPC32, F.Addend - 4 - F.Tail)
    else if F.Kind = fxAbs32 then
      FObj.Reloc(F.Section, F.Offset, Sym, orAbs32, F.Addend)
    else if F.Kind = fxAbs64 then
      FObj.Reloc(F.Section, F.Offset, Sym, orAbs64, F.Addend)
    else
      FObj.Reloc(F.Section, F.Offset, Sym, orTpOff32, F.Addend);
  end;
end;

function TAsm.Run(const AText: string): TMirObject;
var
  I, From, N: Int;
begin
  FObj := TMirObject.Create();
  try
    FSection := osText;
    N := Length(AText);
    From := 0;
    FLine := 0;
    for I := 0 to N - 1 do
      if AText[I] = 10 then
      begin
        FLine := FLine + 1;
        if I > From then
          Line(Copy(AText, From, I - From));
        From := I + 1;
      end;
    if From < N then
    begin
      FLine := FLine + 1;
      Line(Copy(AText, From, N - From));
    end;
    Settle();
  except
    FObj.Free();
    FObj := nil;
    raise;
  end;
  Result := FObj;
end;

function MirAssemble(const AText: string): TMirObject;
var
  A: TAsm;
begin
  A := TAsm.Create();
  try
    Result := A.Run(AText);
  finally
    A.Free();
  end;
end;

end.
