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

procedure TEmitter.LoadTo(AOperand: TMirOperand; const AReg: string);
begin
  CheckType(AOperand.Typ);
  if AOperand.IsReg then
    Ins('movq ' + Home(AOperand.Reg) + ', ' + AReg)
  else if (AOperand.Value >= -2147483648) and (AOperand.Value <= 2147483647) then
    Ins('movq $' + IntToStr(AOperand.Value) + ', ' + AReg)
  else
    Ins('movabsq $' + IntToStr(AOperand.Value) + ', ' + AReg);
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
    Ins('movq %rax, ' + Home(AInstr.Dest));
  end;
end;

procedure TEmitter.EmitConvert(AInstr: TMirInstr);
var
  From: TMirType;
begin
  From := AInstr.Arg(0).Typ;
  CheckType(From);
  CheckType(AInstr.Typ);
  LoadTo(AInstr.Arg(0), '%rax');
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
begin
  CheckType(AInstr.Typ);
  LoadTo(AInstr.Arg(0), '%rax');
  LoadTo(AInstr.Arg(1), '%rcx');
  case AInstr.Op of
    moAdd: Ins('addq %rcx, %rax');
    moSub: Ins('subq %rcx, %rax');
    moMul: Ins('imulq %rcx, %rax');
    moAnd: Ins('andq %rcx, %rax');
    moOr:  Ins('orq %rcx, %rax');
    moXor: Ins('xorq %rcx, %rax');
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

procedure TEmitter.EmitCompare(AInstr: TMirInstr);
var
  CC: string;
begin
  LoadTo(AInstr.Arg(0), '%rax');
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
  case AInstr.Cond of
    mcEq:  CC := 'e';
    mcNe:  CC := 'ne';
    mcSLt: CC := 'l';
    mcSLe: CC := 'le';
    mcSGt: CC := 'g';
    mcSGe: CC := 'ge';
    mcULt: CC := 'b';
    mcULe: CC := 'be';
    mcUGt: CC := 'a';
  else
    CC := 'ae';
  end;
  Ins('set' + CC + ' %al');
  StoreDest(AInstr);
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
          Ins('movq %rax, ' + Home(AInstr.Dest));
        end;
      moSymAddr:
        begin
          Ins('leaq ' + AInstr.Sym + '(%rip), %rax');
          Ins('movq %rax, ' + Home(AInstr.Dest));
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
          Ins('movq %rax, ' + Home(AInstr.Dest));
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
        Ins('jmp ' + LabelOf(AInstr.Target));
      moCondBr:
        begin
          LoadTo(AInstr.Arg(0), '%rax');
          Ins('testq %rax, %rax');
          Ins('jne ' + LabelOf(AInstr.Target));
          Ins('jmp ' + LabelOf(AInstr.ElseTarget));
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
          Ins('jmp ' + LabelOf(AInstr.Target));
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
end;

procedure TEmitter.Run;
var
  I, J, Ofs: Int;
  Managed: Boolean;
  S: TMirSlot;
  P: TMirParam;
  Blk: TMirBlock;
begin
  FHomes := TMirHomes.Create(FFunc);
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
    for J := 0 to Blk.Instrs.Count - 1 do
      EmitInstr(Blk.Instr(J));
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
