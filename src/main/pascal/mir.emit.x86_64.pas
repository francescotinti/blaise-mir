{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.emit.x86_64;

{ Turns one IR function into x86-64 assembly (AT&T syntax, System V calling
  convention), as the lines between the routine's entry label and its .type
  line.

  There is no register allocation yet: every IR register lives in an 8-byte
  cell of the frame and each instruction loads its operands into rax/rcx,
  works there, and stores the result.  A value narrower than 64 bits is kept
  zero-extended in its cell.  Registers that are dead share cells (see
  mir.homes), so the frame does not grow with the routine's length.  This is
  the simplest correct selection; allocation to machine registers comes with
  the optimisation stage.

  A shift count is taken modulo 64, as the machine does.

  A managed slot is zeroed in the prologue.  The frame owns the slots from
  the label after that up to the label of the last block; both go into the
  routine's record for the unwind table, with each slot's frame offset.

  Covered: the integer types and ptr, calls (arguments past the sixth go on
  the stack), retain and release of strings and class references.  Anything else raises
  EMirEmitUnsupported. }

interface

uses
  Classes, SysUtils, mir.types, mir.instr, mir.unwind, mir.homes, mir.opt;

type
  EMirEmitUnsupported = class(Exception);

{ AId makes the function's local labels unique within the assembly file.
  AUnwind receives what the frame owns; it may be nil for a function without
  managed slots. }
{ ADebugLines, when given, receives 'label=line' for every line marker of
  the function, the label put where that line's code begins. }
procedure EmitX86_64(AFunc: TMirFunction; AId: Int; ALines: TStringList;
  AUnwind: TUnwRoutine = nil; ADebugLines: TStringList = nil);

implementation

type
  TEmitter = class
  private
    FFunc: TMirFunction;
    FId: Int;
    FOut: TStringList;
    FUnwind: TUnwRoutine;
    FFrame: Int;
    FSlotOfs: array of Int;       { per slot: offset from rbp }
    FHomes: TMirHomes;            { owned: the cell of each register }
    FUses: array of Int;          { how many times each register is read }
    FNext: string;                { the block emitted after this one, '' for none }
    FInRax: Int;                  { the register whose value rax holds, or -1 }
    FNextHi: TMirType;            { the type of the callhi that follows the instruction, or mtVoid }
    FCallFloat: Boolean;          { the call just made left its first word in %xmm0 }
    FPendReg: Int;                { a transient register not computed yet, or -1 }
    FPend: string;                { the address expression that is its value }
    FMarkers: Int;
    FFloatConsts: Int;        { the float constants emitted so far }
    FNilSkips: Int;           { the retains and releases that test for nil }
  public
    FDebugLines: TStringList;     { not owned; nil when no one asked }
  private
    procedure Unsupported(const AWhat: string);
    procedure Ins(const AText: string);
    procedure PlaceDebugVars();
    function Home(AReg: Int): string;
    function LabelOf(const ABlock: string): string;
    procedure CheckType(ATyp: TMirType);
    procedure LoadTo(AOperand: TMirOperand; const AReg: string);
    procedure EmitFastPath;
    function Direct(AOperand: TMirOperand): string;
    function MemOf(AInstr: TMirInstr; AIndex: Int; const AScratch: string): string;
    procedure Jump(const ATarget: string);
    procedure Keep(ADest: Int);
    function InMachine(AReg: Int): Boolean;
    function At(AOperand: TMirOperand): string;
    function CopyInPlace(AInstr: TMirInstr): Boolean;
    function UpdateInPlace(AInstr: TMirInstr; AVar: Int): Boolean;
    procedure Compare(AInstr: TMirInstr);
    procedure EmitBranchOn(ACompare, ABranch: TMirInstr);
    procedure ZeroExtend(ATyp: TMirType);
    procedure StoreDest(AInstr: TMirInstr);
    procedure EmitConvert(AInstr: TMirInstr);
    procedure EmitBinary(AInstr: TMirInstr);
    procedure EmitCompare(AInstr: TMirInstr);
    procedure ToXmm(AOperand: TMirOperand; const AXmm: string);
    procedure EmitFloatBinary(AInstr: TMirInstr);
    procedure EmitFloatCompare(AInstr: TMirInstr);
    procedure EmitFloatConvert(AInstr: TMirInstr);
    function EmitFloatCall(AInstr: TMirInstr; AFirst: Int): Int;
    function TakesOrGivesFloats: Boolean;
    procedure EmitCall(AInstr: TMirInstr);
    procedure EmitArc(AInstr: TMirInstr);
    procedure EmitInstr(AInstr: TMirInstr);
  public
    constructor Create(AFunc: TMirFunction; AId: Int; ALines: TStringList;
      AUnwind: TUnwRoutine);
    procedure Run;
    procedure Peephole(AFrom: Int);
  end;

function ArgReg(AIndex: Int): string;
begin
  case AIndex of
    0: Result := '%rdi';
    1: Result := '%rsi';
    2: Result := '%rdx';
    3: Result := '%rcx';
    4: Result := '%r8';
  else
    Result := '%r9';
  end;
end;

constructor TEmitter.Create(AFunc: TMirFunction; AId: Int; ALines: TStringList;
  AUnwind: TUnwRoutine);
begin
  FFunc := AFunc;
  FId := AId;
  FOut := ALines;
  FUnwind := AUnwind;
end;

procedure TEmitter.Unsupported(const AWhat: string);
begin
  raise EMirEmitUnsupported.Create(AWhat);
end;

procedure TEmitter.Ins(const AText: string);
begin
  FOut.Add(#9 + AText);
  { A raise does not come back, and the address it would come back to is
    what a debugger takes for the place of the raise: it must not be the
    first of the next statement. }
  if (FDebugLines <> nil) and
     ((Copy(AText, 0, 12) = 'callq _Raise') or (Copy(AText, 0, 14) = 'callq _Reraise')) then
    FOut.Add(#9'nop');
end;

{ The machine registers a call preserves, in the order cells take them. }
function MachineReg(AIndex: Int): string;
begin
  case AIndex of
    0: Result := '%rbx';
    1: Result := '%r12';
    2: Result := '%r13';
    3: Result := '%r14';
    4: Result := '%r15';
    5: Result := '%r10';
  else
    Result := '%r11';
  end;
end;

{ Where a register lives: a machine register, or a cell of the frame.  The
  frame holds first what the machine registers in use held on entry, then
  the cells. }
function TEmitter.Home(AReg: Int): string;
var
  C: Int;
begin
  C := FHomes.Cell[AReg];
  if C < 0 then
    Unsupported('register %' + IntToStr(AReg) + ', which nothing defines');
  if FHomes.Machine[C] >= 0 then
    Result := MachineReg(FHomes.Machine[C])
  else
    Result := IntToStr(-8 * (FHomes.MachineUsed + FHomes.Frame[C] + 1)) + '(%rbp)';
end;

{ Where a debugger finds each variable of the source: the offset of its
  slot, or of the cell of its register.  One that is in neither -- a
  register nothing defines, or one kept in a machine register -- is left
  out rather than described wrongly. }
procedure TEmitter.PlaceDebugVars();
var
  I, J: Int;
  V: TMirDebugVar;

  function CellOffset(AReg: Int; out AOfs: Int): Boolean;
  var
    C: Int;
  begin
    Result := False;
    if (AReg < 0) or (AReg >= FFunc.RegCount) then
      Exit;
    C := FHomes.Cell[AReg];
    if (C < 0) or (FHomes.Machine[C] >= 0) then
      Exit;
    AOfs := -8 * (FHomes.MachineUsed + FHomes.Frame[C] + 1);
    Result := True;
  end;

begin
  for I := 0 to FFunc.DebugVars.Count - 1 do
  begin
    V := TMirDebugVar(FFunc.DebugVars.Items[I]);
    V.Placed := False;
    if V.Slot <> '' then
    begin
      for J := 0 to FFunc.Slots.Count - 1 do
        if TMirSlot(FFunc.Slots.Items[J]).Name = V.Slot then
        begin
          V.Offset := FSlotOfs[J];
          V.Placed := True;
        end;
    end
    else
      V.Placed := CellOffset(V.Reg, V.Offset);
    if V.Placed and V.IsOpen then
      V.Placed := CellOffset(V.HighReg, V.HighOffset);
  end;
end;

function TEmitter.LabelOf(const ABlock: string): string;
begin
  Result := '.Lmir' + IntToStr(FId) + '_' + ABlock;
end;

{ A float lives where an integer would, as its bits: a general register or
  a place in the frame.  A 32-bit one is the low half, the high half zero;
  nothing computes with it but the two conversions to and from 64 bits.  It visits %xmm0 and %xmm1 for the time
  of an operation, and the %xmm registers the convention names when it is
  an argument or a result. }
procedure TEmitter.CheckType(ATyp: TMirType);
begin
  if (not MirIsInt(ATyp)) and (ATyp <> mtPtr) and (not MirIsFloat(ATyp)) then
    Unsupported('values of type ' + MirTypeName(ATyp));
end;

{ rax is every instruction's working register.  FInRax names the register
  whose value it holds, when it holds one: what was just computed is most
  often what the next instruction reads, and is then not loaded again.
  Whatever changes rax says so: StoreDest (rax is the result), a load into
  rax (rax is that register), or FInRax := -1. }
procedure TEmitter.LoadTo(AOperand: TMirOperand; const AReg: string);
begin
  CheckType(AOperand.Typ);
  if AOperand.IsReg and (AOperand.Reg = FPendReg) then
  begin
    { a sum not computed yet: computed where it is wanted }
    Ins('leaq ' + FPend + ', ' + AReg);
    FPendReg := -1;
    if AReg = '%rax' then
      FInRax := AOperand.Reg;
    Exit;
  end;
  if AReg = '%rax' then
  begin
    if AOperand.IsReg and (FInRax = AOperand.Reg) then
      Exit;
    if AOperand.IsReg and FHomes.Transient[AOperand.Reg] then
      Unsupported('a transient register that is no longer at hand: %' + IntToStr(AOperand.Reg) + ' wanted in ' + AReg);
    FInRax := -1;
    if AOperand.IsReg then
      FInRax := AOperand.Reg;
  end
  else if AOperand.IsReg and (FInRax = AOperand.Reg) and
          not (MirOpt and InMachine(AOperand.Reg)) then
  begin
    Ins('movq %rax, ' + AReg);
    Exit;
  end
  else if AOperand.IsReg and FHomes.Transient[AOperand.Reg] then
    Unsupported('a transient register that is no longer at hand: %' + IntToStr(AOperand.Reg) + ' wanted in ' + AReg);
  if AOperand.IsReg then
    Ins('movq ' + Home(AOperand.Reg) + ', ' + AReg)
  else if (AOperand.Value >= -2147483648) and (AOperand.Value <= 2147483647) then
    Ins('movq $' + IntToStr(AOperand.Value) + ', ' + AReg)
  else
    Ins('movabsq $' + IntToStr(AOperand.Value) + ', ' + AReg);
end;

{ The operand as an instruction can take it without a register of its own:
  a constant of 32 bits or the place where a value lives.  '' for one that
  has to be loaded. }
function TEmitter.Direct(AOperand: TMirOperand): string;
begin
  Result := '';
  if AOperand.IsReg then
  begin
    { a machine register or a place in the frame: the instructions that ask
      take either }
    if FHomes.Cell[AOperand.Reg] >= 0 then
      Result := Home(AOperand.Reg);
  end
  else if (AOperand.Value >= -2147483648) and (AOperand.Value <= 2147483647) then
    Result := '$' + IntToStr(AOperand.Value);
end;

{ The memory operand of a load or a store.  From a slot or a symbol it is
  written whole.  From a register (argument AIndex) the register has to be
  in a machine register: the working register when the value is there, its
  own when it lives in one and the optimiser is on, else AScratch, loaded
  here. }
function TEmitter.MemOf(AInstr: TMirInstr; AIndex: Int; const AScratch: string): string;
var
  I: Int;
  O: TMirOperand;
  D, Base: string;
begin
  if AInstr.Addr = makSlot then
  begin
    for I := 0 to FFunc.Slots.Count - 1 do
      if TMirSlot(FFunc.Slots.Items[I]).Name = AInstr.Sym then
        Exit(IntToStr(FSlotOfs[I] + AInstr.Disp) + '(%rbp)');
    Unsupported('unknown slot ' + AInstr.Sym);
  end;
  if AInstr.Addr = makSym then
  begin
    if AInstr.Disp > 0 then
      Exit(AInstr.Sym + '+' + IntToStr(AInstr.Disp) + '(%rip)');
    if AInstr.Disp < 0 then
      Exit(AInstr.Sym + IntToStr(AInstr.Disp) + '(%rip)');
    Exit(AInstr.Sym + '(%rip)');
  end;
  D := '';
  if AInstr.Disp <> 0 then
    D := IntToStr(AInstr.Disp);
  O := AInstr.Arg(AIndex);
  if MirOpt and O.IsReg and InMachine(O.Reg) and (O.Reg <> FPendReg) then
    Base := Home(O.Reg)
  else if O.IsReg and (FInRax = O.Reg) and (MirOpt or (AScratch = '%rax')) then
    Base := '%rax'
  else
  begin
    LoadTo(O, AScratch);
    Base := AScratch;
  end;
  Result := D + '(' + Base + ')';
end;

{ Stores the working register as the value of ADest, unless the next
  instruction takes it from there and nothing else reads it. }
procedure TEmitter.Keep(ADest: Int);
begin
  if not FHomes.Transient[ADest] then
    Ins('movq %rax, ' + Home(ADest));
end;

function TEmitter.InMachine(AReg: Int): Boolean;
begin
  Result := (FHomes.Cell[AReg] >= 0) and (FHomes.Machine[FHomes.Cell[AReg]] >= 0);
end;

{ Where an instruction can read the operand: the working register when it
  is there, else as Direct says. }
function TEmitter.At(AOperand: TMirOperand): string;
begin
  { optimising, a value with a machine register is read there even when the
    working register holds it too: the working register is then free of
    it, and what went through it can go straight to its place }
  if MirOpt and AOperand.IsReg and InMachine(AOperand.Reg) then
    Result := Home(AOperand.Reg)
  else if AOperand.IsReg and (FInRax = AOperand.Reg) then
    Result := '%rax'
  else
    Result := Direct(AOperand);
end;

function IsMemory(const APlace: string): Boolean;
begin
  Result := (Length(APlace) > 0) and (APlace[Length(APlace) - 1] = ')');
end;

{ A copy of a whole word made in one move, from where the value is to where
  it goes, the working register left alone.  False when it takes two. }
function TEmitter.CopyInPlace(AInstr: TMirInstr): Boolean;
var
  S: TMirOperand;
  Src: string;
begin
  Result := False;
  S := AInstr.Arg(0);
  if (AInstr.Dest < 0) or FHomes.Transient[AInstr.Dest] or
     not (AInstr.Typ in [mtI64, mtPtr]) or not (S.Typ in [mtI64, mtPtr]) then
    Exit;
  if S.IsReg and ((FInRax = S.Reg) or (S.Reg = AInstr.Dest)) then
    Exit;
  Src := Direct(S);
  if (Src = '') or (IsMemory(Src) and not InMachine(AInstr.Dest)) then
    Exit;
  Ins('movq ' + Src + ', ' + Home(AInstr.Dest));
  if FInRax = AInstr.Dest then
    FInRax := -1;
  Result := True;
end;

{ AVar := AVar op X, computed where AVar lives.  AInstr is the operation,
  whose result nothing reads but the copy into AVar.  False when it cannot
  be done in one instruction; nothing is emitted then. }
function TEmitter.UpdateInPlace(AInstr: TMirInstr; AVar: Int): Boolean;
var
  A, B: TMirOperand;
  Src, Op: string;
begin
  Result := False;
  A := AInstr.Arg(0);
  B := AInstr.Arg(1);
  if not (A.IsReg and (A.Reg = AVar)) then
  begin
    if (AInstr.Op = moSub) or not (B.IsReg and (B.Reg = AVar)) then
      Exit;
    A := AInstr.Arg(1);
    B := AInstr.Arg(0);
  end;
  if B.IsReg and (B.Reg = AVar) then
    Exit;
  if not (A.Typ in [mtI64, mtPtr]) or not (B.Typ in [mtI64, mtPtr]) then
    Exit;
  Src := At(B);
  if (Src = '') or (IsMemory(Src) and not InMachine(AVar)) then
    Exit;
  case AInstr.Op of
    moAdd: Op := 'addq ';
    moSub: Op := 'subq ';
    moAnd: Op := 'andq ';
    moOr:  Op := 'orq ';
  else
    Op := 'xorq ';
  end;
  Ins(Op + Src + ', ' + Home(AVar));
  if FInRax = AVar then
    FInRax := -1;
  Result := True;
end;

{ A jump, unless the target is the block that comes next. }
procedure TEmitter.Jump(const ATarget: string);
begin
  if ATarget <> FNext then
    Ins('jmp ' + LabelOf(ATarget));
end;

{ Clears the bits of rax above a value of type ATyp. }
procedure TEmitter.ZeroExtend(ATyp: TMirType);
begin
  case ATyp of
    mtI8:  Ins('movzbq %al, %rax');
    mtI16: Ins('movzwq %ax, %rax');
    mtI32: Ins('movl %eax, %eax');
  end;
end;

procedure TEmitter.StoreDest(AInstr: TMirInstr);
begin
  if AInstr.Dest >= 0 then
  begin
    ZeroExtend(AInstr.Typ);
    Keep(AInstr.Dest);
  end;
  FInRax := AInstr.Dest;
end;

procedure TEmitter.EmitConvert(AInstr: TMirInstr);
var
  From: TMirType;
begin
  From := AInstr.Arg(0).Typ;
  CheckType(From);
  CheckType(AInstr.Typ);
  LoadTo(AInstr.Arg(0), '%rax');
  if AInstr.Op in [moSExt, moZExt] then
    FInRax := -1;
  case AInstr.Op of
    moSExt:
      case From of
        mtI8:  Ins('movsbq %al, %rax');
        mtI16: Ins('movswq %ax, %rax');
        mtI32: Ins('movslq %eax, %rax');
      end;
    moZExt:
      ZeroExtend(From);
    moTrunc, moBitcast:
      ;
  else
    Unsupported(MirOpName(AInstr.Op));
  end;
  StoreDest(AInstr);
end;

procedure TEmitter.EmitBinary(AInstr: TMirInstr);
var
  Src: string;
  A, B: TMirOperand;
  D: Int64;
begin
  CheckType(AInstr.Typ);
  A := AInstr.Arg(0);
  B := AInstr.Arg(1);
  if (AInstr.Op in [moAdd, moSub]) and (AInstr.Typ in [mtI64, mtPtr]) and (AInstr.Dest >= 0) and
     A.IsReg and (A.Typ in [mtI64, mtPtr]) and InMachine(A.Reg) and (FInRax <> A.Reg) and
     (not B.IsReg) and (B.Value > -2147483647) and (B.Value < 2147483647) then
  begin
    { a machine register and a constant: one instruction, the register left
      as it is.  A result only the next instruction reads waits, so that it
      is computed straight into the register that instruction wants it in. }
    D := B.Value;
    if AInstr.Op = moSub then
      D := -D;
    FInRax := -1;
    if FHomes.Transient[AInstr.Dest] then
    begin
      FPend := IntToStr(D) + '(' + Home(A.Reg) + ')';
      FPendReg := AInstr.Dest;
      Exit;
    end;
    Ins('leaq ' + IntToStr(D) + '(' + Home(A.Reg) + '), %rax');
    StoreDest(AInstr);
    Exit;
  end;
  { when the order does not matter, the operand at hand goes first }
  if (AInstr.Op in [moAdd, moMul, moAnd, moOr, moXor]) and B.IsReg and (FInRax = B.Reg) and
     not (A.IsReg and (A.Reg = B.Reg)) then
  begin
    A := AInstr.Arg(1);
    B := AInstr.Arg(0);
  end;
  LoadTo(A, '%rax');
  FInRax := -1;
  Src := '';
  if AInstr.Op in [moAdd, moSub, moMul, moAnd, moOr, moXor] then
  begin
    { the second operand where it is, when the instruction can take it there }
    Src := Direct(B);
    if (AInstr.Op = moMul) and (not B.IsReg) and (Src <> '') then
    begin
      Ins('imulq ' + Src + ', %rax, %rax');
      StoreDest(AInstr);
      Exit;
    end;
  end
  else if (AInstr.Op in [moShl, moLShr, moAShr]) and (AInstr.Typ = mtI64) and
          (not B.IsReg) and (B.Value >= 0) and (B.Value <= 63) then
  begin
    case AInstr.Op of
      moShl:  Ins('shlq $' + IntToStr(B.Value) + ', %rax');
      moLShr: Ins('shrq $' + IntToStr(B.Value) + ', %rax');
    else
      Ins('sarq $' + IntToStr(B.Value) + ', %rax');
    end;
    StoreDest(AInstr);
    Exit;
  end;
  if Src = '' then
  begin
    LoadTo(B, '%rcx');
    Src := '%rcx';
  end;
  case AInstr.Op of
    moAdd: Ins('addq ' + Src + ', %rax');
    moSub: Ins('subq ' + Src + ', %rax');
    moMul: Ins('imulq ' + Src + ', %rax');
    moAnd: Ins('andq ' + Src + ', %rax');
    moOr:  Ins('orq ' + Src + ', %rax');
    moXor: Ins('xorq ' + Src + ', %rax');
  else
    if AInstr.Typ <> mtI64 then
      Unsupported(MirOpName(AInstr.Op) + ' of ' + MirTypeName(AInstr.Typ));
    case AInstr.Op of
      moShl:  Ins('shlq %cl, %rax');
      moLShr: Ins('shrq %cl, %rax');
      moAShr: Ins('sarq %cl, %rax');
      moSDiv, moSRem:
        begin
          Ins('cqto');
          Ins('idivq %rcx');
          if AInstr.Op = moSRem then
            Ins('movq %rdx, %rax');
        end;
      moUDiv, moURem:
        begin
          Ins('xorl %edx, %edx');
          Ins('divq %rcx');
          if AInstr.Op = moURem then
            Ins('movq %rdx, %rax');
        end;
    else
      Unsupported(MirOpName(AInstr.Op));
    end;
  end;
  StoreDest(AInstr);
end;

function CondCode(ACond: TMirCond): string;
begin
  case ACond of
    mcEq:  Result := 'e';
    mcNe:  Result := 'ne';
    mcSLt: Result := 'l';
    mcSLe: Result := 'le';
    mcSGt: Result := 'g';
    mcSGe: Result := 'ge';
    mcULt: Result := 'b';
    mcULe: Result := 'be';
    mcUGt: Result := 'a';
  else
    Result := 'ae';
  end;
end;

function Opposite(ACond: TMirCond): TMirCond;
begin
  case ACond of
    mcEq:  Result := mcNe;
    mcNe:  Result := mcEq;
    mcSLt: Result := mcSGe;
    mcSLe: Result := mcSGt;
    mcSGt: Result := mcSLe;
    mcSGe: Result := mcSLt;
    mcULt: Result := mcUGe;
    mcULe: Result := mcUGt;
    mcUGt: Result := mcULe;
  else
    Result := mcULt;
  end;
end;

{ Sets the flags for the comparison. }
procedure TEmitter.Compare(AInstr: TMirInstr);
var
  Src: string;
  A: TMirOperand;
begin
  { a value that has a place is compared there }
  A := AInstr.Arg(0);
  if A.IsReg and (A.Typ in [mtI64, mtPtr]) and (FHomes.Cell[A.Reg] >= 0) and
     ((FInRax <> A.Reg) or (MirOpt and InMachine(A.Reg))) then
  begin
    Src := At(AInstr.Arg(1));
    if (Src <> '') and not (IsMemory(Src) and not InMachine(A.Reg)) then
    begin
      Ins('cmpq ' + Src + ', ' + Home(A.Reg));
      Exit;
    end;
  end;
  LoadTo(AInstr.Arg(0), '%rax');
  if AInstr.Arg(0).Typ in [mtI64, mtPtr] then
  begin
    Src := Direct(AInstr.Arg(1));
    if Src <> '' then
    begin
      Ins('cmpq ' + Src + ', %rax');
      Exit;
    end;
  end;
  if MirOpt and (not AInstr.Arg(1).IsReg) and (AInstr.Arg(1).Value >= 0) and
     (AInstr.Arg(1).Value <= 2147483647) and
     ((AInstr.Arg(0).Typ = mtI32) or
      ((AInstr.Arg(0).Typ in [mtI8, mtI16]) and
       not (AInstr.Cond in [mcSLt, mcSLe, mcSGt, mcSGe]))) then
  begin
    { a narrow value against a constant: the constant in the instruction }
    Ins('cmpl $' + IntToStr(AInstr.Arg(1).Value) + ', %eax');
    Exit;
  end;
  FInRax := -1;
  LoadTo(AInstr.Arg(1), '%rcx');
  { A narrow value is zero-extended in its home, which already orders it
    as unsigned; a signed comparison of 8 or 16 bits extends the sign first.
    (Upstream's assembler has no cmpb or cmpw.) }
  case AInstr.Arg(0).Typ of
    mtI8, mtI16:
      if AInstr.Cond in [mcSLt, mcSLe, mcSGt, mcSGe] then
      begin
        if AInstr.Arg(0).Typ = mtI8 then
        begin
          Ins('movsbq %al, %rax');
          Ins('movsbq %cl, %rcx');
        end
        else
        begin
          Ins('movswq %ax, %rax');
          Ins('movswq %cx, %rcx');
        end;
        Ins('cmpq %rcx, %rax');
      end
      else
        Ins('cmpl %ecx, %eax');
    mtI32: Ins('cmpl %ecx, %eax');
  else
    Ins('cmpq %rcx, %rax');
  end;
end;

procedure TEmitter.ToXmm(AOperand: TMirOperand; const AXmm: string);
begin
  LoadTo(AOperand, '%rax');
  Ins('movq %rax, ' + AXmm);
end;

{ Left in %xmm1 and right in %xmm0, as upstream has them. }
procedure TEmitter.EmitFloatBinary(AInstr: TMirInstr);
begin
  if AInstr.Typ = mtF32 then
  begin
    { at 32 bits, as upstream works two 32-bit floats out }
    ToXmm(AInstr.Arg(0), '%xmm1');
    ToXmm(AInstr.Arg(1), '%xmm0');
    case AInstr.Op of
      moFAdd: Ins('addss %xmm0, %xmm1');
      moFSub: Ins('subss %xmm0, %xmm1');
      moFMul: Ins('mulss %xmm0, %xmm1');
    else
      Ins('divss %xmm0, %xmm1');
    end;
    Ins('movaps %xmm1, %xmm0');
    Ins('movd %xmm0, %eax');
    FInRax := -1;
    StoreDest(AInstr);
    Exit;
  end;
  if AInstr.Typ <> mtF64 then
    Unsupported('arithmetic on ' + MirTypeName(AInstr.Typ));
  ToXmm(AInstr.Arg(0), '%xmm1');
  ToXmm(AInstr.Arg(1), '%xmm0');
  case AInstr.Op of
    moFAdd: Ins('addsd %xmm0, %xmm1');
    moFSub: Ins('subsd %xmm0, %xmm1');
    moFMul: Ins('mulsd %xmm0, %xmm1');
  else
    Ins('divsd %xmm0, %xmm1');
  end;
  Ins('movapd %xmm1, %xmm0');
  Ins('movq %xmm0, %rax');
  FInRax := -1;
  StoreDest(AInstr);
end;

{ As IEEE 754 and upstream have it: with a NaN on either side every
  comparison is false, except <> which is true.  Below and at-most are asked
  as above and at-least with the sides exchanged, so that the unordered
  case, which sets the carry, reads false. }
procedure TEmitter.EmitFloatCompare(AInstr: TMirInstr);
begin
  if AInstr.Arg(0).Typ <> mtF64 then
    Unsupported('comparison of ' + MirTypeName(AInstr.Arg(0).Typ));
  ToXmm(AInstr.Arg(0), '%xmm1');
  ToXmm(AInstr.Arg(1), '%xmm0');
  FInRax := -1;
  if AInstr.Cond in [mcSLt, mcSLe] then
    Ins('ucomisd %xmm1, %xmm0')
  else
    Ins('ucomisd %xmm0, %xmm1');
  case AInstr.Cond of
    mcEq:
      begin
        Ins('sete %al');
        Ins('setnp %cl');
        Ins('andl %ecx, %eax');
      end;
    mcNe:
      begin
        Ins('setne %al');
        Ins('setp %cl');
        Ins('orl %ecx, %eax');
      end;
    mcSLt, mcSGt: Ins('seta %al');
    mcSLe, mcSGe: Ins('setae %al');
  else
    Unsupported('float comparison ' + MirCondName(AInstr.Cond));
  end;
  StoreDest(AInstr);
end;

procedure TEmitter.EmitFloatConvert(AInstr: TMirInstr);
begin
  case AInstr.Op of
    moSIToFP:
      begin
        if (AInstr.Arg(0).Typ <> mtI64) or (AInstr.Typ <> mtF64) then
          Unsupported('conversion of ' + MirTypeName(AInstr.Arg(0).Typ) + ' to ' +
            MirTypeName(AInstr.Typ));
        LoadTo(AInstr.Arg(0), '%rax');
        Ins('cvtsi2sdq %rax, %xmm0');
        Ins('movq %xmm0, %rax');
      end;
    moFPToSI, moFPRound:
      begin
        if (AInstr.Arg(0).Typ <> mtF64) or (AInstr.Typ <> mtI64) then
          Unsupported('conversion of ' + MirTypeName(AInstr.Arg(0).Typ) + ' to ' +
            MirTypeName(AInstr.Typ));
        ToXmm(AInstr.Arg(0), '%xmm0');
        { towards zero, or to the nearest with ties to even: the rounding
          the processor is in unless a program changed it }
        if AInstr.Op = moFPToSI then
          Ins('cvttsd2si %xmm0, %rax')
        else
          Ins('cvtsd2si %xmm0, %rax');
      end;
    moFPTrunc:
      begin
        if (AInstr.Arg(0).Typ <> mtF64) or (AInstr.Typ <> mtF32) then
          Unsupported('conversion of ' + MirTypeName(AInstr.Arg(0).Typ) + ' to ' +
            MirTypeName(AInstr.Typ));
        ToXmm(AInstr.Arg(0), '%xmm0');
        Ins('cvtsd2ss %xmm0, %xmm0');
        Ins('movd %xmm0, %eax');
      end;
    moFSqrt:
      begin
        { the square root, by the processor's own instruction as upstream }
        ToXmm(AInstr.Arg(0), '%xmm0');
        Ins('sqrtsd %xmm0, %xmm0');
        Ins('movq %xmm0, %rax');
      end;
    moFPExt:
      begin
        if (AInstr.Arg(0).Typ <> mtF32) or (AInstr.Typ <> mtF64) then
          Unsupported('conversion of ' + MirTypeName(AInstr.Arg(0).Typ) + ' to ' +
            MirTypeName(AInstr.Typ));
        LoadTo(AInstr.Arg(0), '%rax');
        Ins('movd %eax, %xmm0');
        Ins('cvtss2sd %xmm0, %xmm0');
        Ins('movq %xmm0, %rax');
      end;
  else
    Unsupported(MirOpName(AInstr.Op));
  end;
  FInRax := -1;
  StoreDest(AInstr);
end;

procedure TEmitter.EmitCompare(AInstr: TMirInstr);
begin
  Compare(AInstr);
  FInRax := -1;
  Ins('set' + CondCode(AInstr.Cond) + ' %al');
  StoreDest(AInstr);
end;

{ A comparison read only by the branch that follows it: the flags decide,
  and no truth value is made. }
procedure TEmitter.EmitBranchOn(ACompare, ABranch: TMirInstr);
begin
  Compare(ACompare);
  if ABranch.Target = FNext then
    Ins('j' + CondCode(Opposite(ACompare.Cond)) + ' ' + LabelOf(ABranch.ElseTarget))
  else
  begin
    Ins('j' + CondCode(ACompare.Cond) + ' ' + LabelOf(ABranch.Target));
    Jump(ABranch.ElseTarget);
  end;
end;

{ A call with a float among its arguments: each kind counts its own
  registers, the floats %xmm0 onwards.  What finds no register of its kind
  goes on the stack, in the order of the arguments, the first lowest, in a
  block that keeps the stack aligned to 16; the bytes of that block are
  the result, for the caller to take back. }
function TEmitter.EmitFloatCall(AInstr: TMirInstr; AFirst: Int): Int;
var
  I, Ints, Floats, N: Int;
  A: TMirOperand;
begin
  Ints := 0;
  Floats := 0;
  for I := AFirst to AInstr.Args.Count - 1 do
    if MirIsFloat(AInstr.Arg(I).Typ) then
      Inc(Floats)
    else
      Inc(Ints);
  Result := 0;
  N := 0;
  if Ints > 6 then
    N := N + Ints - 6;
  if Floats > 8 then
    N := N + Floats - 8;
  if N > 0 then
  begin
    { through the working register, which holds nothing an argument still
      needs: a call of more than six arguments takes none from it
      (MirTakesFirst) }
    Result := ((N * 8 + 15) div 16) * 16;
    Ins('subq $' + IntToStr(Result) + ', %rsp');
    Ints := 0;
    Floats := 0;
    N := 0;
    for I := AFirst to AInstr.Args.Count - 1 do
    begin
      A := AInstr.Arg(I);
      if MirIsFloat(A.Typ) then
      begin
        Inc(Floats);
        if Floats <= 8 then
          Continue;
        if not A.IsReg then
          Unsupported('a constant float argument');
      end
      else
      begin
        Inc(Ints);
        if Ints <= 6 then
          Continue;
      end;
      { a 32-bit float is the low half of its word, as upstream leaves it }
      LoadTo(A, '%rax');
      Ins('movq %rax, ' + IntToStr(N * 8) + '(%rsp)');
      Inc(N);
    end;
    FInRax := -1;
  end;
  { the floats first: none of them is the value the working register may
    be holding for an integer argument (MirTakesFirst) }
  Floats := 0;
  for I := AFirst to AInstr.Args.Count - 1 do
  begin
    A := AInstr.Arg(I);
    if not MirIsFloat(A.Typ) then
      Continue;
    if Floats >= 8 then
      Break;
    if not A.IsReg then
      Unsupported('a constant float argument');
    if FInRax = A.Reg then
      Ins('movq %rax, %xmm' + IntToStr(Floats))
    else if FHomes.Transient[A.Reg] then
      Unsupported('a transient float argument that is no longer at hand')
    else if IsMemory(Home(A.Reg)) then
      Ins('movsd ' + Home(A.Reg) + ', %xmm' + IntToStr(Floats))
    else
      Ins('movq ' + Home(A.Reg) + ', %xmm' + IntToStr(Floats));
    Inc(Floats);
  end;
  Ints := 0;
  for I := AFirst to AInstr.Args.Count - 1 do
    if (not MirIsFloat(AInstr.Arg(I).Typ)) and (Ints < 6) then
    begin
      LoadTo(AInstr.Arg(I), ArgReg(Ints));
      Inc(Ints);
    end;
end;

procedure TEmitter.EmitCall(AInstr: TMirInstr);
var
  I, First, OnStack: Int;
  HasFloat: Boolean;
begin
  First := 0;
  if AInstr.Op = moCallInd then
    First := 1;     { the callee comes before the arguments }
  HasFloat := False;
  for I := First to AInstr.Args.Count - 1 do
    if MirIsFloat(AInstr.Arg(I).Typ) then
      HasFloat := True;
  if HasFloat then
  begin
    OnStack := EmitFloatCall(AInstr, First);
    if AInstr.Op = moCallInd then
    begin
      LoadTo(AInstr.Arg(0), '%rax');
      Ins('callq *%rax');
    end
    else
      Ins('callq ' + AInstr.Sym);
    if OnStack > 0 then
      Ins('addq $' + IntToStr(OnStack) + ', %rsp');
    FInRax := -1;
    FCallFloat := MirIsFloat(AInstr.Typ);
    if AInstr.Dest >= 0 then
    begin
      CheckType(AInstr.Typ);
      if FCallFloat and (FNextHi = mtI64) then
        Ins('movq %rax, %rdx');
      if AInstr.Typ = mtF64 then
        Ins('movq %xmm0, %rax')
      else if AInstr.Typ = mtF32 then
        Ins('movd %xmm0, %eax');
      StoreDest(AInstr);
    end;
    Exit;
  end;
  { the seventh argument onwards goes on the stack, the seventh lowest, in
    a block that keeps the stack aligned to 16 }
  OnStack := 0;
  if AInstr.Args.Count - First > 6 then
  begin
    OnStack := (((AInstr.Args.Count - First - 6) * 8 + 15) div 16) * 16;
    Ins('subq $' + IntToStr(OnStack) + ', %rsp');
    for I := First + 6 to AInstr.Args.Count - 1 do
    begin
      LoadTo(AInstr.Arg(I), '%rax');
      Ins('movq %rax, ' + IntToStr((I - First - 6) * 8) + '(%rsp)');
    end;
  end;
  for I := First to AInstr.Args.Count - 1 do
    if I - First < 6 then
      LoadTo(AInstr.Arg(I), ArgReg(I - First));
  if AInstr.Op = moCallInd then
  begin
    LoadTo(AInstr.Arg(0), '%rax');
    Ins('callq *%rax');
  end
  else
    Ins('callq ' + AInstr.Sym);
  if OnStack > 0 then
    Ins('addq $' + IntToStr(OnStack) + ', %rsp');
  FInRax := -1;
  FCallFloat := MirIsFloat(AInstr.Typ);
  if AInstr.Dest >= 0 then
  begin
    CheckType(AInstr.Typ);
    { a second word that came in %rax, behind a first in %xmm0, is kept
      where a callhi looks for it }
    if FCallFloat and (FNextHi = mtI64) then
      Ins('movq %rax, %rdx');
    if AInstr.Typ = mtF64 then
      Ins('movq %xmm0, %rax')
    else if AInstr.Typ = mtF32 then
      Ins('movd %xmm0, %eax');
    StoreDest(AInstr);
  end;
end;

procedure TEmitter.EmitArc(AInstr: TMirInstr);
var
  Routine: string;
  NilTest: Boolean;
begin
  if AInstr.ArcKind = akString then
    Routine := '_String'
  else if AInstr.ArcKind = akClass then
    Routine := '_Class'
  else if AInstr.ArcKind = akDynArray then
    Routine := '_DynArray'
  else
    Unsupported(MirOpName(AInstr.Op) + ' ' + MirArcKindName(AInstr.ArcKind));
  LoadTo(AInstr.Arg(0), '%rdi');
  { nil has no count: the runtime's routines return at once for it, and it
    is what about half of the releases are given (a variable never
    assigned, the old value of a place written once).  Asked here, the
    call is not made. }
  { optimising, the test is left out: on the compiler it bought under 2% of
    the time for 13% of the code (design log, section 108) }
  NilTest := MirHomesPromote and AInstr.Arg(0).IsReg and not MirOpt;
  if NilTest then
  begin
    Inc(FNilSkips);
    Ins('testq %rdi, %rdi');
    Ins('je .Lmirz' + IntToStr(FId) + '_' + IntToStr(FNilSkips));
  end;
  if AInstr.Op = moRetain then
    Ins('callq ' + Routine + 'AddRef')
  else
    Ins('callq ' + Routine + 'Release');
  if NilTest then
    FOut.Add('.Lmirz' + IntToStr(FId) + '_' + IntToStr(FNilSkips) + ':');
  FInRax := -1;
end;

procedure TEmitter.EmitInstr(AInstr: TMirInstr);
var
  I, Ofs: Int;
  Mem: string;
begin
  if MirIsIntBinary(AInstr.Op) then
    EmitBinary(AInstr)
  else if MirIsFloatBinary(AInstr.Op) then
    EmitFloatBinary(AInstr)
  else
    case AInstr.Op of
      moFCmp:
        EmitFloatCompare(AInstr);
      moSIToFP, moFPToSI, moFPRound, moFPTrunc, moFPExt, moFSqrt:
        EmitFloatConvert(AInstr);
      moFConst:
        begin
          { the number as the assembler reads it, beside the code as
            upstream puts its own }
          Inc(FFloatConsts);
          Ins('movsd .Lmirf' + IntToStr(FId) + '_' + IntToStr(FFloatConsts) + '(%rip), %xmm0');
          FOut.Add('.section .rodata');
          FOut.Add('.balign 8');
          FOut.Add('.Lmirf' + IntToStr(FId) + '_' + IntToStr(FFloatConsts) + ':');
          Ins('.double ' + AInstr.Sym);
          FOut.Add('.text');
          Ins('movq %xmm0, %rax');
          FInRax := -1;
          StoreDest(AInstr);
        end;
      moCopy:
        if not CopyInPlace(AInstr) then
        begin
          LoadTo(AInstr.Arg(0), '%rax');
          StoreDest(AInstr);
        end;
      moSExt, moZExt, moTrunc, moBitcast:
        EmitConvert(AInstr);
      moICmp:
        EmitCompare(AInstr);
      moCall, moCallInd:
        EmitCall(AInstr);
      moCallHi:
        begin
          { the call before it left the first word at home, which moved
            nothing else.  The second word is in the next register of its
            class: %rdx behind %rax and %xmm1 behind %xmm0, or the first of
            the other class (which the call moved to %rdx when it was %rax) }
          if not MirIsFloat(AInstr.Typ) then
            Ins('movq %rdx, %rax')
          else if FCallFloat then
            Ins('movq %xmm1, %rax')
          else
            Ins('movq %xmm0, %rax');
          FInRax := -1;
          StoreDest(AInstr);
        end;
      moRetain, moRelease:
        EmitArc(AInstr);
      moLine:
        if FDebugLines <> nil then
        begin
          Inc(FMarkers);
          FOut.Add('.Lmirl' + IntToStr(FId) + '_' + IntToStr(FMarkers) + ':');
          FDebugLines.Add('.Lmirl' + IntToStr(FId) + '_' + IntToStr(FMarkers) + '=' +
            IntToStr(AInstr.Arg(0).Value));
        end;
      moSlotAddr:
        begin
          for I := 0 to FFunc.Slots.Count - 1 do
            if TMirSlot(FFunc.Slots.Items[I]).Name = AInstr.Sym then
              Ins('leaq ' + IntToStr(FSlotOfs[I] + AInstr.Disp) + '(%rbp), %rax');
          Keep(AInstr.Dest);
          FInRax := AInstr.Dest;
        end;
      moSymAddr:
        begin
          if AInstr.Disp > 0 then
            Ins('leaq ' + AInstr.Sym + '+' + IntToStr(AInstr.Disp) + '(%rip), %rax')
          else if AInstr.Disp < 0 then
            Ins('leaq ' + AInstr.Sym + IntToStr(AInstr.Disp) + '(%rip), %rax')
          else
            Ins('leaq ' + AInstr.Sym + '(%rip), %rax');
          Keep(AInstr.Dest);
          FInRax := AInstr.Dest;
        end;
      moTlsAddr:
        begin
          { the thread's block, then the variable's fixed place in it }
          Ins('movq %fs:0, %rax');
          Ins('leaq ' + AInstr.Sym + '@tpoff(%rax), %rax');
          Keep(AInstr.Dest);
          FInRax := AInstr.Dest;
        end;
      moLoad:
        begin
          CheckType(AInstr.Typ);
          Mem := MemOf(AInstr, 0, '%rax');
          case AInstr.Typ of
            mtI8:  Ins('movzbq ' + Mem + ', %rax');
            mtI16: Ins('movzwq ' + Mem + ', %rax');
            mtI32, mtF32: Ins('movl ' + Mem + ', %eax');
          else
            Ins('movq ' + Mem + ', %rax');
          end;
          Keep(AInstr.Dest);
          FInRax := AInstr.Dest;
        end;
      moStore:
        begin
          CheckType(AInstr.Typ);
          if MirOpt and (not AInstr.Arg(0).IsReg) and (AInstr.Arg(0).Value >= -2147483648) and
             (AInstr.Arg(0).Value <= 2147483647) then
          begin
            { a constant goes to memory as it is, the working register left
              alone }
            Mem := MemOf(AInstr, 1, '%rcx');
            case AInstr.Typ of
              mtI8:  Ins('movb $' + IntToStr(AInstr.Arg(0).Value) + ', ' + Mem);
              mtI16: Ins('movw $' + IntToStr(AInstr.Arg(0).Value) + ', ' + Mem);
              mtI32, mtF32: Ins('movl $' + IntToStr(AInstr.Arg(0).Value) + ', ' + Mem);
            else
              Ins('movq $' + IntToStr(AInstr.Arg(0).Value) + ', ' + Mem);
            end;
          end
          else if MirOpt and AInstr.Arg(0).IsReg and (AInstr.Typ in [mtI64, mtPtr, mtF64]) and
                  InMachine(AInstr.Arg(0).Reg) then
            { from the machine register the value lives in }
            Ins('movq ' + Home(AInstr.Arg(0).Reg) + ', ' + MemOf(AInstr, 1, '%rcx'))
          else if MirOpt and (AInstr.Addr = makReg) and AInstr.Arg(1).IsReg and
                  (FInRax = AInstr.Arg(1).Reg) and not InMachine(AInstr.Arg(1).Reg) and
                  not (AInstr.Arg(0).IsReg and (AInstr.Arg(0).Reg = AInstr.Arg(1).Reg)) then
          begin
            { the address is in the working register: the value comes
              through the other one }
            LoadTo(AInstr.Arg(0), '%rcx');
            Mem := '(%rax)';
            if AInstr.Disp <> 0 then
              Mem := IntToStr(AInstr.Disp) + '(%rax)';
            case AInstr.Typ of
              mtI8:  Ins('movb %cl, ' + Mem);
              mtI16: Ins('movw %cx, ' + Mem);
              mtI32, mtF32: Ins('movl %ecx, ' + Mem);
            else
              Ins('movq %rcx, ' + Mem);
            end;
          end
          else
          begin
            LoadTo(AInstr.Arg(0), '%rax');
            Mem := MemOf(AInstr, 1, '%rcx');
            case AInstr.Typ of
              mtI8:  Ins('movb %al, ' + Mem);
              mtI16: Ins('movw %ax, ' + Mem);
              mtI32, mtF32: Ins('movl %eax, ' + Mem);
            else
              Ins('movq %rax, ' + Mem);
            end;
          end;
        end;
      moBr:
        Jump(AInstr.Target);
      moCondBr:
        begin
          LoadTo(AInstr.Arg(0), '%rax');
          Ins('testq %rax, %rax');
          if AInstr.Target = FNext then
            Ins('je ' + LabelOf(AInstr.ElseTarget))
          else
          begin
            Ins('jne ' + LabelOf(AInstr.Target));
            Jump(AInstr.ElseTarget);
          end;
        end;
      moTry:
        begin
          { _blaise_setjmp answers zero now and non-zero when an exception
            comes back to this frame }
          Ofs := 0;
          for I := 0 to FFunc.Slots.Count - 1 do
            if TMirSlot(FFunc.Slots.Items[I]).Name = AInstr.Sym then
              Ofs := FSlotOfs[I];
          if Ofs = 0 then
            Unsupported('try with unknown slot ' + AInstr.Sym);
          Ins('leaq ' + IntToStr(Ofs) + '(%rbp), %rdi');
          Ins('callq _PushExcFrame');
          Ins('leaq ' + IntToStr(Ofs) + '(%rbp), %rdi');
          Ins('callq _blaise_setjmp');
          Ins('testl %eax, %eax');
          Ins('jnz ' + LabelOf(AInstr.ElseTarget));
          Jump(AInstr.Target);
        end;
      moRet:
        begin
          if (AInstr.Args.Count = 2) and
             (MirIsFloat(AInstr.Arg(0).Typ) or MirIsFloat(AInstr.Arg(1).Typ)) then
          begin
            { two words of which one at least is a float: each in the
              first free register of its class }
            if not MirIsFloat(AInstr.Arg(0).Typ) then
            begin
              LoadTo(AInstr.Arg(1), '%rax');
              Ins('movq %rax, %xmm0');
              FInRax := -1;
              LoadTo(AInstr.Arg(0), '%rax');
            end
            else
            begin
              if MirIsFloat(AInstr.Arg(1).Typ) then
              begin
                LoadTo(AInstr.Arg(1), '%rax');
                Ins('movq %rax, %xmm1');
                FInRax := -1;
              end;
              LoadTo(AInstr.Arg(0), '%rax');
              Ins('movq %rax, %xmm0');
              FInRax := -1;
              if not MirIsFloat(AInstr.Arg(1).Typ) then
                LoadTo(AInstr.Arg(1), '%rax');
            end;
          end
          else
          begin
          if AInstr.Args.Count = 2 then
            LoadTo(AInstr.Arg(1), '%rdx');
          if AInstr.Args.Count > 0 then
          begin
            LoadTo(AInstr.Arg(0), '%rax');
            if MirIsFloat(AInstr.Arg(0).Typ) then
              Ins('movq %rax, %xmm0');
          end;
          end;
          for I := 0 to FHomes.MachineUsed - 1 do
            Ins('movq ' + IntToStr(-8 * (I + 1)) + '(%rbp), ' + MachineReg(I));
          Ins('movq %rbp, %rsp');
          Ins('popq %rbp');
          Ins('ret');
        end;
      moUnreachable:
        { the one trapping instruction upstream's assembler encodes: a
          privileged instruction, so it faults in user mode }
        Ins('hlt');
    else
      Unsupported(MirOpName(AInstr.Op));
    end;
  { only these leave in rax a value FInRax describes }
  if not (MirIsIntBinary(AInstr.Op) or MirIsFloatBinary(AInstr.Op) or
          (AInstr.Op in [moFCmp, moSIToFP, moFPToSI, moFPRound, moFPTrunc, moFPExt, moFSqrt, moFConst]) or
          (AInstr.Op in [moCopy, moSExt, moZExt, moTrunc, moBitcast, moICmp, moLine,
                         moSlotAddr, moSymAddr, moTlsAddr, moLoad, moStore, moCondBr, moCall, moCallInd,
                         moCallHi, moRetain, moRelease])) then
    FInRax := -1;
end;

{ A routine that begins by testing its arguments and, one way, returns an
  argument or a constant: that way needs no frame and no saved register.
  It is emitted ahead of the routine, which follows whole and takes the
  other way; the test is made again there, and gives the same answer.

  The values are followed from the entry: a register is an argument, a
  constant, or unknown.  Copies, jumps and line markers are stepped over;
  one comparison of an argument with an argument or a constant, read by the
  branch after it, is the test; anything else ends the attempt. }
function TEmitter.TakesOrGivesFloats: Boolean;
var
  I: Int;
begin
  Result := MirIsFloat(FFunc.RetType);
  for I := 0 to FFunc.Params.Count - 1 do
    if MirIsFloat(TMirParam(FFunc.Params.Items[I]).Typ) then
      Result := True;
end;

procedure TEmitter.EmitFastPath;
var
  Kind, Kind2: array of Int;     { 0 unknown, 1 an argument, 2 a constant }
  Val, Val2: array of Int64;     { which argument, or the constant }
  N, R, B, J, Steps, Way, RetKind: Int;
  RetVal: Int64;
  Blk: TMirBlock;
  X, Cmp, Br: TMirInstr;
  P: TMirParam;
  Left, Right, Start: string;
  Found, Stop: Boolean;

  procedure Sym(AOp: TMirOperand; out AKind: Int; out AVal: Int64);
  begin
    AKind := 0;
    AVal := 0;
    if AOp.IsReg then
    begin
      AKind := Kind2[AOp.Reg];
      AVal := Val2[AOp.Reg];
    end
    else if MirIsInt(AOp.Typ) or (AOp.Typ = mtPtr) then
    begin
      AKind := 2;
      AVal := AOp.Value;
    end;
  end;

  function BlockIndex(const AName: string): Int;
  var
    Q: Int;
  begin
    Result := -1;
    for Q := 0 to FFunc.Blocks.Count - 1 do
      if FFunc.Block(Q).Name = AName then
        Exit(Q);
  end;

  { Steps from the start of block AStart to the first instruction that is
    not a copy, a jump or a line marker; B and J say where it is. }
  procedure Walk(AStart: Int);
  var
    K: Int;
    V: Int64;
  begin
    B := AStart;
    J := 0;
    X := nil;
    while (B >= 0) and (Steps < 64) do
    begin
      Blk := FFunc.Block(B);
      if J >= Blk.Instrs.Count then
        Exit;
      X := Blk.Instr(J);
      Inc(Steps);
      if X.Op = moLine then
        Inc(J)
      else if (X.Op = moCopy) and (X.Dest >= 0) then
      begin
        Sym(X.Arg(0), K, V);
        if (K = 1) and not (X.Typ in [mtI64, mtPtr]) then
          K := 0;
        Kind2[X.Dest] := K;
        Val2[X.Dest] := V;
        Inc(J);
      end
      else if X.Op = moBr then
      begin
        B := BlockIndex(X.Target);
        J := 0;
      end
      else
        Exit;
      X := nil;
    end;
    X := nil;
  end;

begin
  N := FFunc.RegCount;
  SetLength(Kind, N);
  SetLength(Val, N);
  SetLength(Kind2, N);
  SetLength(Val2, N);
  for R := 0 to N - 1 do
  begin
    Kind2[R] := 0;
    Val2[R] := 0;
  end;
  for R := 0 to FFunc.Params.Count - 1 do
  begin
    P := TMirParam(FFunc.Params.Items[R]);
    if (R < 6) and (P.Typ in [mtI64, mtPtr]) then
    begin
      Kind2[P.Reg] := 1;
      Val2[P.Reg] := R;
    end;
  end;
  Steps := 0;
  Walk(0);
  if (X = nil) or (X.Op <> moICmp) or (X.Dest < 0) or (FUses[X.Dest] <> 1) or
     (J + 1 >= Blk.Instrs.Count) then
    Exit;
  Cmp := X;
  Br := Blk.Instr(J + 1);
  if (Br.Op <> moCondBr) or (not Br.Arg(0).IsReg) or (Br.Arg(0).Reg <> Cmp.Dest) then
    Exit;
  if not (Cmp.Arg(0).Typ in [mtI64, mtPtr]) or not (Cmp.Arg(1).Typ in [mtI64, mtPtr]) then
    Exit;
  Sym(Cmp.Arg(0), R, RetVal);
  if R <> 1 then
    Exit;
  Left := ArgReg(RetVal);
  Sym(Cmp.Arg(1), R, RetVal);
  if R = 1 then
    Right := ArgReg(RetVal)
  else if (R = 2) and (RetVal >= -2147483648) and (RetVal <= 2147483647) then
    Right := '$' + IntToStr(RetVal)
  else
    Exit;
  for R := 0 to N - 1 do
  begin
    Kind[R] := Kind2[R];
    Val[R] := Val2[R];
  end;
  Found := False;
  Stop := False;
  Way := 0;
  while (Way < 2) and (not Found) and (not Stop) do
  begin
    for R := 0 to N - 1 do
    begin
      Kind2[R] := Kind[R];
      Val2[R] := Val[R];
    end;
    Steps := 0;
    if Way = 0 then
      Walk(BlockIndex(Br.Target))
    else
      Walk(BlockIndex(Br.ElseTarget));
    if (X <> nil) and (X.Op = moRet) then
    begin
      RetKind := -1;       { nothing to return }
      RetVal := 0;
      if X.Args.Count > 0 then
        Sym(X.Arg(0), RetKind, RetVal);
      if (RetKind <> 0) and
         not ((RetKind = 1) and not (X.Arg(0).Typ in [mtI64, mtPtr])) then
        Found := True;
    end;
    if not Found then
      Inc(Way);
  end;
  if not Found then
    Exit;
  Start := '.Lmir' + IntToStr(FId) + '.whole';
  Ins('cmpq ' + Right + ', ' + Left);
  if Way = 0 then
    Ins('j' + CondCode(Opposite(Cmp.Cond)) + ' ' + Start)
  else
    Ins('j' + CondCode(Cmp.Cond) + ' ' + Start);
  if RetKind = 1 then
    Ins('movq ' + ArgReg(RetVal) + ', %rax')
  else if RetKind = 2 then
  begin
    if (RetVal >= -2147483648) and (RetVal <= 2147483647) then
      Ins('movq $' + IntToStr(RetVal) + ', %rax')
    else
      Ins('movabsq $' + IntToStr(RetVal) + ', %rax');
  end;
  Ins('ret');
  FOut.Add(Start + ':');
end;

procedure TEmitter.Run;
var
  I, J, K, Ofs, St: Int;
  AK: TMirArcKind;
  Managed, HasFloat: Boolean;
  S: TMirSlot;
  P: TMirParam;
  Blk: TMirBlock;
  Ins1, Ins2: TMirInstr;
begin
  FHomes := TMirHomes.Create(FFunc);
  FInRax := -1;
  FPendReg := -1;
  FNext := '';
  SetLength(FUses, FFunc.RegCount);
  for I := 0 to FFunc.RegCount - 1 do
    FUses[I] := 0;
  for I := 0 to FFunc.Blocks.Count - 1 do
  begin
    Blk := FFunc.Block(I);
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins1 := Blk.Instr(J);
      for K := 0 to Ins1.Args.Count - 1 do
        if Ins1.Arg(K).IsReg then
          FUses[Ins1.Arg(K).Reg] := FUses[Ins1.Arg(K).Reg] + 1;
    end;
  end;
  Ofs := 8 * (FHomes.MachineUsed + FHomes.FrameCount);
  SetLength(FSlotOfs, FFunc.Slots.Count);
  for I := 0 to FFunc.Slots.Count - 1 do
  begin
    S := TMirSlot(FFunc.Slots.Items[I]);
    if (S.Align <> 1) and (S.Align <> 2) and (S.Align <> 4) and (S.Align <> 8) and
       (S.Align <> 16) then
      Unsupported('slot alignment ' + IntToStr(S.Align));
    Ofs := Ofs + S.Size;
    Ofs := ((Ofs + S.Align - 1) div S.Align) * S.Align;
    FSlotOfs[I] := -Ofs;
  end;
  FFrame := ((Ofs + 15) div 16) * 16;
  if FFunc.DebugVars <> nil then
    PlaceDebugVars();

  { not when lines are marked for a debugger: a breakpoint on a line of the
    short way would not be reached }
  { nor with floats, whose arguments are not in the registers it reads }
  if MirHomesPromote and (FDebugLines = nil) and not TakesOrGivesFloats() then
    EmitFastPath();
  Ins('pushq %rbp');
  Ins('movq %rsp, %rbp');
  if FFrame > 0 then
    Ins('subq $' + IntToStr(FFrame) + ', %rsp');
  { the caller's values of the machine registers this routine uses }
  for I := 0 to FHomes.MachineUsed - 1 do
    Ins('movq ' + MachineReg(I) + ', ' + IntToStr(-8 * (I + 1)) + '(%rbp)');
  HasFloat := False;
  for I := 0 to FFunc.Params.Count - 1 do
    if MirIsFloat(TMirParam(FFunc.Params.Items[I]).Typ) then
      HasFloat := True;
  if HasFloat then
  begin
    { each kind counts its own registers; what finds none is on the
      stack, above the return address, in the order of the parameters }
    J := 0;
    K := 0;
    St := 0;
    for I := 0 to FFunc.Params.Count - 1 do
    begin
      P := TMirParam(FFunc.Params.Items[I]);
      CheckType(P.Typ);
      if P.Typ = mtF32 then
      begin
        { the low half of the register; what the high half holds is the
          caller's leftovers }
        if K >= 8 then
        begin
          Ins('movl ' + IntToStr(16 + St * 8) + '(%rbp), %eax');
          Ins('movq %rax, ' + Home(P.Reg));
          Inc(St);
          Continue;
        end;
        Ins('movd %xmm' + IntToStr(K) + ', %eax');
        Ins('movq %rax, ' + Home(P.Reg));
        Inc(K);
        Continue;
      end;
      if P.Typ = mtF64 then
      begin
        if K >= 8 then
        begin
          Ins('movq ' + IntToStr(16 + St * 8) + '(%rbp), %rax');
          Ins('movq %rax, ' + Home(P.Reg));
          Inc(St);
          Continue;
        end;
        if IsMemory(Home(P.Reg)) then
          Ins('movsd %xmm' + IntToStr(K) + ', ' + Home(P.Reg))
        else
          Ins('movq %xmm' + IntToStr(K) + ', ' + Home(P.Reg));
        Inc(K);
        Continue;
      end;
      if J >= 6 then
      begin
        Ins('movq ' + IntToStr(16 + St * 8) + '(%rbp), %rax');
        if (P.Typ <> mtI64) and (P.Typ <> mtPtr) then
          ZeroExtend(P.Typ);
        Ins('movq %rax, ' + Home(P.Reg));
        Inc(St);
        Continue;
      end;
      if (P.Typ <> mtI64) and (P.Typ <> mtPtr) then
      begin
        Ins('movq ' + ArgReg(J) + ', %rax');
        ZeroExtend(P.Typ);
        Ins('movq %rax, ' + Home(P.Reg));
      end
      else
        Ins('movq ' + ArgReg(J) + ', ' + Home(P.Reg));
      Inc(J);
    end;
  end
  else
  for I := 0 to FFunc.Params.Count - 1 do
  begin
    P := TMirParam(FFunc.Params.Items[I]);
    CheckType(P.Typ);
    if I >= 6 then
    begin
      { passed on the stack, above the return address }
      Ins('movq ' + IntToStr(16 + (I - 6) * 8) + '(%rbp), %rax');
      if (P.Typ <> mtI64) and (P.Typ <> mtPtr) then
        ZeroExtend(P.Typ);
      Ins('movq %rax, ' + Home(P.Reg));
    end
    else if (P.Typ <> mtI64) and (P.Typ <> mtPtr) then
    begin
      { Only the bits of the argument's type are defined. }
      Ins('movq ' + ArgReg(I) + ', %rax');
      ZeroExtend(P.Typ);
      Ins('movq %rax, ' + Home(P.Reg));
    end
    else
      Ins('movq ' + ArgReg(I) + ', ' + Home(P.Reg));
  end;
  Managed := False;
  for I := 0 to FFunc.Slots.Count - 1 do
  begin
    S := TMirSlot(FFunc.Slots.Items[I]);
    if S.Fields <> '' then
    begin
      { a record whose references the frame owns: each is a slot of the
        table, where it lies in the record }
      if FUnwind = nil then
        Unsupported('managed slots without a record for the unwind table');
      Managed := True;
      for J := 0 to MirFieldCount(S.Fields) - 1 do
      begin
        if not MirFieldAt(S.Fields, J, AK, K) then
          Unsupported('record slot with a malformed list of references');
        Ins('movq $0, ' + IntToStr(FSlotOfs[I] + K) + '(%rbp)');
        if AK = akString then
          FUnwind.AddSlot(FSlotOfs[I] + K, UNW_SHAPE_STRING)
        else if AK = akClass then
          FUnwind.AddSlot(FSlotOfs[I] + K, UNW_SHAPE_CLASS)
        else if AK = akDynArray then
          FUnwind.AddSlot(FSlotOfs[I] + K, UNW_SHAPE_DYNARRAY)
        else
          Unsupported('managed slot of kind ' + MirArcKindName(AK));
      end;
      Continue;
    end;
    if not S.Managed then
      Continue;
    if FUnwind = nil then
      Unsupported('managed slots without a record for the unwind table');
    Managed := True;
    Ins('movq $0, ' + IntToStr(FSlotOfs[I]) + '(%rbp)');
    if S.ArcKind = akString then
      FUnwind.AddSlot(FSlotOfs[I], UNW_SHAPE_STRING)
    else if S.ArcKind = akClass then
      FUnwind.AddSlot(FSlotOfs[I], UNW_SHAPE_CLASS)
    else if S.ArcKind = akDynArray then
      FUnwind.AddSlot(FSlotOfs[I], UNW_SHAPE_DYNARRAY)
    else if S.ArcKind = akWeak then
      FUnwind.AddSlot(FSlotOfs[I], UNW_SHAPE_WEAK)
    else
      Unsupported('managed slot of kind ' + MirArcKindName(S.ArcKind));
  end;
  if Managed then
  begin
    FUnwind.CovLoLbl := '.Lmir' + IntToStr(FId) + '.cov';
    FUnwind.CovHiLbl := LabelOf(FFunc.Block(FFunc.Blocks.Count - 1).Name);
    FOut.Add(FUnwind.CovLoLbl + ':');
  end;
  for I := 0 to FFunc.Blocks.Count - 1 do
  begin
    Blk := FFunc.Block(I);
    FOut.Add(LabelOf(Blk.Name) + ':');
    FInRax := -1;
    FNext := '';
    if I + 1 < FFunc.Blocks.Count then
      FNext := FFunc.Block(I + 1).Name;
    J := 0;
    while J < Blk.Instrs.Count do
    begin
      Ins1 := Blk.Instr(J);
      if FPendReg >= 0 then
      begin
        { the sum the last instruction left for this one }
        if (Ins1.Op = moCopy) and (Ins1.Typ in [mtI64, mtPtr]) and (Ins1.Dest >= 0) and
           Ins1.Arg(0).IsReg and (Ins1.Arg(0).Reg = FPendReg) and
           (not FHomes.Transient[Ins1.Dest]) and InMachine(Ins1.Dest) then
        begin
          Ins('leaq ' + FPend + ', ' + Home(Ins1.Dest));
          if FInRax = Ins1.Dest then
            FInRax := -1;
          FPendReg := -1;
          J := J + 1;
          Continue;
        end;
        K := 0;
        if Ins1.Op = moCall then
          for Ofs := 0 to Ins1.Args.Count - 1 do
            if (Ofs < 6) and Ins1.Arg(Ofs).IsReg and (Ins1.Arg(Ofs).Reg = FPendReg) then
              K := 1;
        if K = 0 then
        begin
          Ins('leaq ' + FPend + ', %rax');
          FInRax := FPendReg;
          FPendReg := -1;
        end;
      end;
      if (Ins1.Op in [moAdd, moSub, moAnd, moOr, moXor]) and (Ins1.Dest >= 0) and
         FHomes.Transient[Ins1.Dest] and (Ins1.Typ in [mtI64, mtPtr]) then
      begin
        { transient: the instruction after it is its one reader }
        Ins2 := Blk.Instr(J + 1);
        if (Ins2.Op = moCopy) and (Ins2.Typ in [mtI64, mtPtr]) and (Ins2.Dest >= 0) and
           (not FHomes.Transient[Ins2.Dest]) and UpdateInPlace(Ins1, Ins2.Dest) then
        begin
          J := J + 2;
          Continue;
        end;
      end;
      if (Ins1.Op = moICmp) and (J + 1 < Blk.Instrs.Count) and (Ins1.Dest >= 0) and
         (FUses[Ins1.Dest] = 1) then
      begin
        Ins2 := Blk.Instr(J + 1);
        if (Ins2.Op = moCondBr) and Ins2.Arg(0).IsReg and (Ins2.Arg(0).Reg = Ins1.Dest) then
        begin
          EmitBranchOn(Ins1, Ins2);
          J := J + 2;
          Continue;
        end;
      end;
      FNextHi := mtVoid;
      if (J + 1 < Blk.Instrs.Count) and (Blk.Instr(J + 1).Op = moCallHi) then
        FNextHi := Blk.Instr(J + 1).Typ;
      EmitInstr(Ins1);
      J := J + 1;
    end;
  end;
end;

{ The instruction of a line: its name and its operands, the last apart.
  False for a line that is not an instruction. }
function SplitLine(const ALine: string; out AName, ASrc, ADst: string): Boolean;
var
  I, Sp, Depth, Comma: Int;
begin
  Result := False;
  AName := '';
  ASrc := '';
  ADst := '';
  if (Length(ALine) < 2) or (ALine[0] <> #9) then
    Exit;
  Sp := -1;
  for I := 1 to Length(ALine) - 1 do
    if ALine[I] = ' ' then
    begin
      Sp := I;
      Break;
    end;
  if Sp < 0 then
  begin
    AName := Copy(ALine, 1, Length(ALine) - 1);
    Exit(True);
  end;
  AName := Copy(ALine, 1, Sp - 1);
  Depth := 0;
  Comma := -1;
  for I := Sp + 1 to Length(ALine) - 1 do
    if ALine[I] = '(' then
      Inc(Depth)
    else if ALine[I] = ')' then
      Dec(Depth)
    else if (ALine[I] = ',') and (Depth = 0) then
      Comma := I;
  if Comma < 0 then
    ADst := Copy(ALine, Sp + 1, Length(ALine) - Sp - 1)
  else
  begin
    ASrc := Copy(ALine, Sp + 1, Comma - Sp - 1);
    I := Comma + 1;
    while (I < Length(ALine)) and (ALine[I] = ' ') do
      Inc(I);
    ADst := Copy(ALine, I, Length(ALine) - I);
  end;
  Result := True;
end;

{ Does the text name the working register, whole or in part. }
function NamesRax(const AText: string): Boolean;
begin
  Result := (Pos('%rax', AText) >= 0) or (Pos('%eax', AText) >= 0) or (Pos('%ax', AText) >= 0) or
            (Pos('%al', AText) >= 0) or (Pos('%ah', AText) >= 0);
end;

function IsLoadName(const AName: string): Boolean;
begin
  Result := (AName = 'movq') or (AName = 'movl') or (AName = 'leaq') or (AName = 'movzbq') or
            (AName = 'movzwq') or (AName = 'movsbq') or (AName = 'movswq') or (AName = 'movslq') or
            (AName = 'movabsq');
end;

{ The instructions that read and write only the operands they name. }
function IsPlainName(const AName: string): Boolean;
begin
  Result := IsLoadName(AName) or
    (AName = 'movw') or (AName = 'movb') or (AName = 'addq') or (AName = 'subq') or
    (AName = 'andq') or (AName = 'orq') or (AName = 'xorq') or (AName = 'xorl') or
    (AName = 'cmpq') or (AName = 'cmpl') or (AName = 'testq') or (AName = 'testl') or
    (AName = 'shlq') or (AName = 'shrq') or (AName = 'sarq') or (AName = 'negq') or
    (AName = 'notq') or (AName = 'nop') or (AName = 'movsd') or (AName = 'movss') or
    (AName = 'movd') or (Copy(AName, 0, 3) = 'set');
end;

function Low32(const AReg: string): string;
begin
  if (Length(AReg) = 4) and (AReg[2] >= 'a') then
    Result := '%e' + Copy(AReg, 2, 2)       { %rbx: %ebx }
  else
    Result := AReg + 'd';                   { %r10: %r10d }
end;

{ A value that goes through the working register to somewhere else, and is
  not read from the working register again, goes there directly: a load
  into %rax followed by a move out of it becomes one instruction.  What
  comes after is read as far as it takes to know that %rax is written
  before it is read: the emitter keeps nothing in %rax across a label of
  its own or a call, and reads the result of a routine from it only at
  ret. }
procedure TEmitter.Peephole(AFrom: Int);
var
  I: Int;
  N1, S1, D1, N2, S2, D2, Merged: string;

  function RaxDead(AAt: Int): Boolean;
  var
    J: Int;
    L, N, S, D: string;
  begin
    Result := False;
    J := AAt;
    while (J < FOut.Count) and (J < AAt + 64) do
    begin
      L := FOut.Strings[J];
      if (Length(L) > 0) and (L[0] <> #9) then
        { one of the emitter's labels: nothing is kept in %rax across it }
        Exit((Copy(L, 0, 5) = '.Lmir') and (L[Length(L) - 1] = ':'));
      if not SplitLine(L, N, S, D) then
        Exit(False);
      if NamesRax(S) or NamesRax(D) then
        Exit(IsLoadName(N) and ((D = '%rax') or (D = '%eax')) and (not NamesRax(S)) and
             ((N <> 'movl') or (D = '%eax')) and ((N = 'movl') or (D = '%rax')));
      if (N = 'callq') or (N = 'jmp') then
        Exit(True);
      if not (IsPlainName(N) or ((Length(N) > 1) and (N[0] = 'j'))) then
        Exit(False);
      Inc(J);
    end;
  end;

begin
  I := AFrom;
  while I + 1 < FOut.Count do
  begin
    if SplitLine(FOut.Strings[I], N1, S1, D1) and IsLoadName(N1) and (N1 <> 'movabsq') and
       (((N1 = 'movl') and (D1 = '%eax')) or ((N1 <> 'movl') and (D1 = '%rax'))) and
       (S1 <> '%rax') and (S1 <> '%eax') and (S1 <> '%ax') and (S1 <> '%al') and
       SplitLine(FOut.Strings[I + 1], N2, S2, D2) and (N2 = 'movq') and (S2 = '%rax') and
       (D2 <> '') and (not NamesRax(D2)) and (Pos('%xmm', D2) < 0) and (Pos('%xmm', S1) < 0) then
    begin
      Merged := '';
      if N1 = 'movq' then
      begin
        if not (IsMemory(S1) and IsMemory(D2)) then
          Merged := 'movq ' + S1 + ', ' + D2;
      end
      else if not IsMemory(D2) then
      begin
        if N1 = 'movl' then
          Merged := 'movl ' + S1 + ', ' + Low32(D2)
        else
          Merged := N1 + ' ' + S1 + ', ' + D2;
      end;
      if (Merged <> '') and RaxDead(I + 2) then
      begin
        FOut.Delete(I + 1);
        if (N1 = 'movq') and (S1 = D2) then
          FOut.Delete(I)
        else
        begin
          FOut.Strings[I] := #9 + Merged;
          Inc(I);
        end;
        Continue;
      end;
    end;
    Inc(I);
  end;
end;

procedure EmitX86_64(AFunc: TMirFunction; AId: Int; ALines: TStringList;
  AUnwind: TUnwRoutine; ADebugLines: TStringList);
var
  E: TEmitter;
  Start: Int;
begin
  E := TEmitter.Create(AFunc, AId, ALines, AUnwind);
  E.FDebugLines := ADebugLines;
  Start := ALines.Count;
  try
    E.Run();
    if MirOpt then
      E.Peephole(Start);
  finally
    E.Free();
  end;
end;

end.
