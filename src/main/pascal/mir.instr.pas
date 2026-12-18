{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.instr;

(* The IR's data model: a module of functions, a function of basic blocks, a
  block of three-address instructions ending in one terminator.

  Registers are numbered per function and are not in SSA form: a register
  may be assigned more than once, but always with the same type.  Storage
  with an address is a named slot of the function's frame.

  The textual form (mir.print writes it, mir.parse reads it):

      func @Fib(%0: i64): i64 {
        slot $tmp 16 8
      entry:
        %1 = icmp slt i64 %0, 2
        condbr %1, base, rec
      base:
        ret i64 %0
      rec:
        %2 = sub i64 %0, 1
        %3 = call i64 @Fib(i64 %2)
        ret i64 %3
      }

  retain, release and boundscheck are instructions rather than calls so that
  a pass can see and remove them.

  A slot declared 'slot $s 8 8 managed class' (or string) holds a reference
  the frame owns.  It is nil when the function is entered, and when an
  exception unwinds past the frame the runtime releases what it holds.  That
  stops where control reaches the function's last block, which is its
  epilogue: the one block with a ret, releasing the slots itself.

  The address of a load or a store is a register, as in 'load i64, %3', or,
  once the optimiser has been over the function, a register, a slot or a
  symbol with a constant added: 'load i64, %3, 8', 'load i64, $tmp, 8',
  'store i64 %1, @Count'.  slotaddr and symaddr take the constant too:
  '%2 = symaddr @Text, 24'.

  'line 42' marks where the code of source line 42 begins.  It computes
  nothing; an emitter asked for debug information puts a label there.

  'try $buf, body, handler' is a terminator.  It pushes the exception frame
  that lives in the slot $buf (512 bytes, aligned to 16) and goes on in
  body.  While that frame is pushed, an exception raised here or in a callee
  enters handler; a call to _PopExcFrame takes the frame off.  On entry to
  handler every register holds the value it had when the exception was
  raised, which may be any value it took since the try: whatever keeps
  registers out of memory has to keep in memory, inside the region, the ones
  live into a handler. *)

interface

uses
  Classes, SysUtils, contnrs, mir.types;

const
  { a line marker holds the line, and the column times this }
  MIR_LINE_COLUMN = 10000000;

type
  TMirOp = (
    moCopy,
    moAdd, moSub, moMul, moSDiv, moUDiv, moSRem, moURem,
    moAnd, moOr, moXor, moShl, moLShr, moAShr,
    moFAdd, moFSub, moFMul, moFDiv,
    moICmp, moFCmp,
    moSExt, moZExt, moTrunc, moSIToFP, moFPToSI, moFPRound, moFPExt, moFPTrunc, moFSqrt, moBitcast,
    moLoad, moStore, moSlotAddr, moSymAddr, moTlsAddr, moFConst,
    moCall, moCallInd, moCallHi,
    moRetain, moRelease, moBoundsCheck, moLine,
    moBr, moCondBr, moTry, moRet, moUnreachable);

  TMirCond = (mcEq, mcNe, mcSLt, mcSLe, mcSGt, mcSGe, mcULt, mcULe, mcUGt, mcUGe);

  { What a retain or release acts on; selects the runtime routine. }
  { akWeak is a slot's kind only: a word the runtime knows of and clears
    when the object it points at goes (_WeakAssign, _WeakClear); it counts
    no reference, and nothing is retained or released with it }
  TMirArcKind = (akString, akClass, akIntf, akDynArray, akWeak);

  { What the address of a load or a store starts from: the register that is
    its address operand, or a slot of the frame, or a symbol, which the
    instruction then names itself with no operand for the address.  The
    lowering writes only the first; the optimiser makes the others. }
  TMirAddrKind = (makReg, makSlot, makSym);

  { A register or an integer constant, with the type it is used at. }
  TMirOperand = class
  public
    IsReg: Boolean;
    Typ: TMirType;
    Reg: Int;
    Value: Int64;       { the constant; a float's bit pattern }
  end;

  TMirInstr = class
  public
    Op: TMirOp;
    Dest: Int;              { -1 when the instruction defines no register }
    Typ: TMirType;          { type of Dest; of the value for store and ret;
                              of the result for call (void: none) }
    Args: TObjectList;      { owned TMirOperand }
    Cond: TMirCond;         { icmp, fcmp }
    ArcKind: TMirArcKind;   { retain, release }
    Sym: string;            { call: routine; symaddr: symbol; slotaddr and try: slot;
                              load and store from a slot or a symbol: its name }
    Addr: TMirAddrKind;     { load, store }
    Disp: Int64;            { load, store, slotaddr, symaddr: bytes added to the address }
    Target: string;         { br; condbr when true; try: the protected body }
    ElseTarget: string;     { condbr when false; try: the handler }
    constructor Create(AOp: TMirOp);
    destructor Destroy; override;
    function Arg(AIndex: Int): TMirOperand;
  end;

  TMirBlock = class
  public
    Name: string;
    Instrs: TObjectList;    { owned TMirInstr }
    constructor Create(const AName: string);
    destructor Destroy; override;
    function Instr(AIndex: Int): TMirInstr;
  end;

  TMirSlot = class
  public
    Name: string;
    Size: Int;
    Align: Int;
    Managed: Boolean;       { the frame owns the reference the slot holds }
    ArcKind: TMirArcKind;   { of that reference, when Managed }
    Fields: string;         { for a record the frame owns the references of:
                              the kind and offset of each, as in
                              'string 0 class 8'; '' otherwise }
  end;

  TMirParam = class
  public
    Reg: Int;
    Typ: TMirType;
  end;

  { A variable of the source, for a debugger: where the emitter put it.
    Lowering names the register or the slot; the emitter fills the offsets. }
  TMirDebugVar = class
  public
    Name: string;
    Desc: TObject;          { the front end's description of its type; not owned }
    Reg: Int;               { the register that holds it, or -1 }
    Slot: string;           { the slot that holds it, or '' }
    Indirect: Boolean;      { what is held is its address }
    IsParam, IsVarParam, IsConstParam: Boolean;
    IsOpen: Boolean;        { an open array: Reg holds where its elements start }
    HighReg: Int;           { for one, the register of its last index }
    Order: Int;             { where it comes among the routine's variables }
    Placed: Boolean;        { the emitter found it in the frame }
    Offset: Int;            { from the frame pointer }
    HighOffset: Int;
  end;

  TMirFunction = class
  public
    Name: string;
    DebugVars: TObjectList; { owned TMirDebugVar; nil unless asked for }
    RetType: TMirType;
    Params: TObjectList;    { owned TMirParam }
    Slots: TObjectList;     { owned TMirSlot }
    Blocks: TObjectList;    { owned TMirBlock; the first is the entry }
    RegCount: Int;          { registers are 0 .. RegCount - 1 }
    constructor Create(const AName: string; ARetType: TMirType);
    destructor Destroy; override;
    function Block(AIndex: Int): TMirBlock;
    function FindBlock(const AName: string): TMirBlock;
    function BlockIndex(const AName: string): Int;
    function FindSlot(const AName: string): TMirSlot;
  end;

  TMirModule = class
  public
    Functions: TObjectList; { owned TMirFunction }
    constructor Create;
    destructor Destroy; override;
    function Func(AIndex: Int): TMirFunction;
    function Find(const AName: string): TMirFunction;
  end;

function MirOpName(AOp: TMirOp): string;
function ParseMirOp(const AName: string; out AOp: TMirOp): Boolean;
function MirCondName(ACond: TMirCond): string;
function ParseMirCond(const AName: string; out ACond: TMirCond): Boolean;
function MirArcKindName(AKind: TMirArcKind): string;
function ParseMirArcKind(const AName: string; out AKind: TMirArcKind): Boolean;
{ The references a record's description lists (TMirSlot.Fields). }
function MirFieldCount(const AFields: string): Int;
function MirFieldAt(const AFields: string; AIndex: Int; out AKind: TMirArcKind;
  out AOffset: Int): Boolean;
function MirIsTerminator(AOp: TMirOp): Boolean;
function MirIsIntBinary(AOp: TMirOp): Boolean;
function MirIsFloatBinary(AOp: TMirOp): Boolean;
function MirIsConversion(AOp: TMirOp): Boolean;

implementation

function MirOpName(AOp: TMirOp): string;
begin
  case AOp of
    moCopy: Result := 'copy';
    moAdd: Result := 'add';
    moSub: Result := 'sub';
    moMul: Result := 'mul';
    moSDiv: Result := 'sdiv';
    moUDiv: Result := 'udiv';
    moSRem: Result := 'srem';
    moURem: Result := 'urem';
    moAnd: Result := 'and';
    moOr: Result := 'or';
    moXor: Result := 'xor';
    moShl: Result := 'shl';
    moLShr: Result := 'lshr';
    moAShr: Result := 'ashr';
    moFAdd: Result := 'fadd';
    moFSub: Result := 'fsub';
    moFMul: Result := 'fmul';
    moFDiv: Result := 'fdiv';
    moICmp: Result := 'icmp';
    moFCmp: Result := 'fcmp';
    moSExt: Result := 'sext';
    moZExt: Result := 'zext';
    moTrunc: Result := 'trunc';
    moSIToFP: Result := 'sitofp';
    moFPToSI: Result := 'fptosi';
    moFPRound: Result := 'fpround';
    moFPExt: Result := 'fpext';
    moFPTrunc: Result := 'fptrunc';
    moFSqrt: Result := 'fsqrt';
    moBitcast: Result := 'bitcast';
    moLoad: Result := 'load';
    moStore: Result := 'store';
    moSlotAddr: Result := 'slotaddr';
    moSymAddr: Result := 'symaddr';
    moTlsAddr: Result := 'tlsaddr';
    moFConst: Result := 'fconst';
    moCall: Result := 'call';
    moCallInd: Result := 'calli';
    moCallHi: Result := 'callhi';
    moRetain: Result := 'retain';
    moRelease: Result := 'release';
    moBoundsCheck: Result := 'boundscheck';
    moLine: Result := 'line';
    moBr: Result := 'br';
    moCondBr: Result := 'condbr';
    moTry: Result := 'try';
    moRet: Result := 'ret';
  else
    Result := 'unreachable';
  end;
end;

function ParseMirOp(const AName: string; out AOp: TMirOp): Boolean;
var
  O: TMirOp;
begin
  Result := False;
  for O := moCopy to moUnreachable do
    if MirOpName(O) = AName then
    begin
      AOp := O;
      Exit(True);
    end;
end;

function MirCondName(ACond: TMirCond): string;
begin
  case ACond of
    mcEq: Result := 'eq';
    mcNe: Result := 'ne';
    mcSLt: Result := 'slt';
    mcSLe: Result := 'sle';
    mcSGt: Result := 'sgt';
    mcSGe: Result := 'sge';
    mcULt: Result := 'ult';
    mcULe: Result := 'ule';
    mcUGt: Result := 'ugt';
  else
    Result := 'uge';
  end;
end;

function ParseMirCond(const AName: string; out ACond: TMirCond): Boolean;
var
  C: TMirCond;
begin
  Result := False;
  for C := mcEq to mcUGe do
    if MirCondName(C) = AName then
    begin
      ACond := C;
      Exit(True);
    end;
end;

function MirArcKindName(AKind: TMirArcKind): string;
begin
  case AKind of
    akString: Result := 'string';
    akClass: Result := 'class';
    akIntf: Result := 'intf';
    akWeak: Result := 'weak';
  else
    Result := 'dynarray';
  end;
end;

{ The AIndex-th word of a text whose words one space separates; '' past
  the last. }
function FieldWord(const AText: string; AIndex: Int): string;
var
  I, N, Start: Int;
begin
  Result := '';
  N := 0;
  Start := 0;
  for I := 0 to Length(AText) do
    if (I = Length(AText)) or (Copy(AText, I, 1) = ' ') then
    begin
      if N = AIndex then
        Exit(Copy(AText, Start, I - Start));
      N := N + 1;
      Start := I + 1;
    end;
end;

function MirFieldCount(const AFields: string): Int;
var
  I: Int;
begin
  if AFields = '' then
    Exit(0);
  Result := 1;
  for I := 0 to Length(AFields) - 1 do
    if Copy(AFields, I, 1) = ' ' then
      Result := Result + 1;
  Result := Result div 2;
end;

function MirFieldAt(const AFields: string; AIndex: Int; out AKind: TMirArcKind;
  out AOffset: Int): Boolean;
var
  K, O: string;
begin
  AKind := akString;
  AOffset := 0;
  K := FieldWord(AFields, AIndex * 2);
  O := FieldWord(AFields, AIndex * 2 + 1);
  if (K = '') or (O = '') then
    Exit(False);
  Result := ParseMirArcKind(K, AKind);
  if Result then
    AOffset := StrToInt(O);
end;

function ParseMirArcKind(const AName: string; out AKind: TMirArcKind): Boolean;
var
  K: TMirArcKind;
begin
  Result := False;
  for K := akString to akWeak do
    if MirArcKindName(K) = AName then
    begin
      AKind := K;
      Exit(True);
    end;
end;

function MirIsTerminator(AOp: TMirOp): Boolean;
begin
  Result := (AOp = moBr) or (AOp = moCondBr) or (AOp = moTry) or (AOp = moRet) or
    (AOp = moUnreachable);
end;

function MirIsIntBinary(AOp: TMirOp): Boolean;
begin
  Result := (Ord(AOp) >= Ord(moAdd)) and (Ord(AOp) <= Ord(moAShr));
end;

function MirIsFloatBinary(AOp: TMirOp): Boolean;
begin
  Result := (Ord(AOp) >= Ord(moFAdd)) and (Ord(AOp) <= Ord(moFDiv));
end;

function MirIsConversion(AOp: TMirOp): Boolean;
begin
  Result := (Ord(AOp) >= Ord(moSExt)) and (Ord(AOp) <= Ord(moBitcast));
end;

constructor TMirInstr.Create(AOp: TMirOp);
begin
  Op := AOp;
  Dest := -1;
  Typ := mtVoid;
  Addr := makReg;
  Disp := 0;
  Args := TObjectList.Create(True);
end;

destructor TMirInstr.Destroy;
begin
  Args.Free();
  inherited Destroy();
end;

function TMirInstr.Arg(AIndex: Int): TMirOperand;
begin
  Result := TMirOperand(Args.Items[AIndex]);
end;

constructor TMirBlock.Create(const AName: string);
begin
  Name := AName;
  Instrs := TObjectList.Create(True);
end;

destructor TMirBlock.Destroy;
begin
  Instrs.Free();
  inherited Destroy();
end;

function TMirBlock.Instr(AIndex: Int): TMirInstr;
begin
  Result := TMirInstr(Instrs.Items[AIndex]);
end;

constructor TMirFunction.Create(const AName: string; ARetType: TMirType);
begin
  Name := AName;
  RetType := ARetType;
  Params := TObjectList.Create(True);
  Slots := TObjectList.Create(True);
  Blocks := TObjectList.Create(True);
  RegCount := 0;
end;

destructor TMirFunction.Destroy;
begin
  DebugVars.Free();
  Blocks.Free();
  Slots.Free();
  Params.Free();
  inherited Destroy();
end;

function TMirFunction.Block(AIndex: Int): TMirBlock;
begin
  Result := TMirBlock(Blocks.Items[AIndex]);
end;

function TMirFunction.BlockIndex(const AName: string): Int;
var
  I: Int;
begin
  for I := 0 to Blocks.Count - 1 do
    if TMirBlock(Blocks.Items[I]).Name = AName then
      Exit(I);
  Result := -1;
end;

function TMirFunction.FindBlock(const AName: string): TMirBlock;
var
  I: Int;
begin
  I := BlockIndex(AName);
  if I < 0 then
    Result := nil
  else
    Result := TMirBlock(Blocks.Items[I]);
end;

function TMirFunction.FindSlot(const AName: string): TMirSlot;
var
  I: Int;
begin
  for I := 0 to Slots.Count - 1 do
    if TMirSlot(Slots.Items[I]).Name = AName then
      Exit(TMirSlot(Slots.Items[I]));
  Result := nil;
end;

constructor TMirModule.Create;
begin
  Functions := TObjectList.Create(True);
end;

destructor TMirModule.Destroy;
begin
  Functions.Free();
  inherited Destroy();
end;

function TMirModule.Func(AIndex: Int): TMirFunction;
begin
  Result := TMirFunction(Functions.Items[AIndex]);
end;

function TMirModule.Find(const AName: string): TMirFunction;
var
  I: Int;
begin
  for I := 0 to Functions.Count - 1 do
    if TMirFunction(Functions.Items[I]).Name = AName then
      Exit(TMirFunction(Functions.Items[I]));
  Result := nil;
end;

end.
