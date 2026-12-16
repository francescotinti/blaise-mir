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
  Classes, SysUtils, mir.types, mir.instr, mir.unwind, mir.homes;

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
    FMarkers: Int;
  public
    FDebugLines: TStringList;     { not owned; nil when no one asked }
  private
    procedure Unsupported(const AWhat: string);
    procedure Ins(const AText: string);
    function Home(AReg: Int): string;
    function LabelOf(const ABlock: string): string;
    procedure CheckType(ATyp: TMirType);
    procedure LoadTo(AOperand: TMirOperand; const AReg: string);
    function Direct(AOperand: TMirOperand): string;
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
    procedure EmitCall(AInstr: TMirInstr);
    procedure EmitArc(AInstr: TMirInstr);
    procedure EmitInstr(AInstr: TMirInstr);
  public
    constructor Create(AFunc: TMirFunction; AId: Int; ALines: TStringList;
      AUnwind: TUnwRoutine);
    procedure Run;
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
end;

{ The machine registers a call preserves, in the order cells take them. }
function MachineReg(AIndex: Int): string;
begin
  case AIndex of
    0: Result := '%rbx';
    1: Result := '%r12';
    2: Result := '%r13';
    3: Result := '%r14';
  else
    Result := '%r15';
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

function TEmitter.LabelOf(const ABlock: string): string;
begin
  Result := '.Lmir' + IntToStr(FId) + '_' + ABlock;
end;

procedure TEmitter.CheckType(ATyp: TMirType);
begin
  if (not MirIsInt(ATyp)) and (ATyp <> mtPtr) then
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
  if AReg = '%rax' then
  begin
    if AOperand.IsReg and (FInRax = AOperand.Reg) then
      Exit;
    if AOperand.IsReg and FHomes.Transient[AOperand.Reg] then
      Unsupported('a transient register that is no longer at hand');
    FInRax := -1;
    if AOperand.IsReg then
      FInRax := AOperand.Reg;
  end
  else if AOperand.IsReg and (FInRax = AOperand.Reg) then
  begin
    Ins('movq %rax, ' + AReg);
    Exit;
  end
  else if AOperand.IsReg and FHomes.Transient[AOperand.Reg] then
    Unsupported('a transient register that is no longer at hand');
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
  if AOperand.IsReg and (FInRax = AOperand.Reg) then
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
begin
  CheckType(AInstr.Typ);
  A := AInstr.Arg(0);
  B := AInstr.Arg(1);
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
  if A.IsReg and (A.Typ in [mtI64, mtPtr]) and (FInRax <> A.Reg) and (FHomes.Cell[A.Reg] >= 0) then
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

procedure TEmitter.EmitCall(AInstr: TMirInstr);
var
  I, First, OnStack: Int;
begin
  First := 0;
  if AInstr.Op = moCallInd then
    First := 1;     { the callee comes before the arguments }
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
  if AInstr.Dest >= 0 then
  begin
    CheckType(AInstr.Typ);
    StoreDest(AInstr);
  end;
end;

procedure TEmitter.EmitArc(AInstr: TMirInstr);
var
  Routine: string;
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
  if AInstr.Op = moRetain then
    Ins('callq ' + Routine + 'AddRef')
  else
    Ins('callq ' + Routine + 'Release');
  FInRax := -1;
end;

procedure TEmitter.EmitInstr(AInstr: TMirInstr);
var
  I, Ofs: Int;
begin
  if MirIsIntBinary(AInstr.Op) then
    EmitBinary(AInstr)
  else
    case AInstr.Op of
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
              Ins('leaq ' + IntToStr(FSlotOfs[I]) + '(%rbp), %rax');
          Keep(AInstr.Dest);
          FInRax := AInstr.Dest;
        end;
      moSymAddr:
        begin
          Ins('leaq ' + AInstr.Sym + '(%rip), %rax');
          Keep(AInstr.Dest);
          FInRax := AInstr.Dest;
        end;
      moLoad:
        begin
          CheckType(AInstr.Typ);
          LoadTo(AInstr.Arg(0), '%rax');
          case AInstr.Typ of
            mtI8:  Ins('movzbq (%rax), %rax');
            mtI16: Ins('movzwq (%rax), %rax');
            mtI32: Ins('movl (%rax), %eax');
          else
            Ins('movq (%rax), %rax');
          end;
          Keep(AInstr.Dest);
          FInRax := AInstr.Dest;
        end;
      moStore:
        begin
          CheckType(AInstr.Typ);
          LoadTo(AInstr.Arg(0), '%rax');
          LoadTo(AInstr.Arg(1), '%rcx');
          case AInstr.Typ of
            mtI8:  Ins('movb %al, (%rcx)');
            mtI16: Ins('movw %ax, (%rcx)');
            mtI32: Ins('movl %eax, (%rcx)');
          else
            Ins('movq %rax, (%rcx)');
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
          if AInstr.Args.Count > 0 then
            LoadTo(AInstr.Arg(0), '%rax');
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
  if not (MirIsIntBinary(AInstr.Op) or
          (AInstr.Op in [moCopy, moSExt, moZExt, moTrunc, moBitcast, moICmp, moLine,
                         moSlotAddr, moSymAddr, moLoad, moStore, moCondBr, moCall, moCallInd,
                         moRetain, moRelease])) then
    FInRax := -1;
end;

procedure TEmitter.Run;
var
  I, J, K, Ofs: Int;
  AK: TMirArcKind;
  Managed: Boolean;
  S: TMirSlot;
  P: TMirParam;
  Blk: TMirBlock;
  Ins1, Ins2: TMirInstr;
begin
  FHomes := TMirHomes.Create(FFunc);
  FInRax := -1;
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

  Ins('pushq %rbp');
  Ins('movq %rsp, %rbp');
  if FFrame > 0 then
    Ins('subq $' + IntToStr(FFrame) + ', %rsp');
  { the caller's values of the machine registers this routine uses }
  for I := 0 to FHomes.MachineUsed - 1 do
    Ins('movq ' + MachineReg(I) + ', ' + IntToStr(-8 * (I + 1)) + '(%rbp)');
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
      EmitInstr(Ins1);
      J := J + 1;
    end;
  end;
end;

procedure EmitX86_64(AFunc: TMirFunction; AId: Int; ALines: TStringList;
  AUnwind: TUnwRoutine; ADebugLines: TStringList);
var
  E: TEmitter;
begin
  E := TEmitter.Create(AFunc, AId, ALines, AUnwind);
  E.FDebugLines := ADebugLines;
  try
    E.Run();
  finally
    E.Free();
  end;
end;

end.
