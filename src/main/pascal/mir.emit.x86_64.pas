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

  There is no register allocation yet: every IR register has an 8-byte home
  in the frame and each instruction loads its operands into rax/rcx, works
  there, and stores the result.  An i8 value is kept zero-extended in its
  home.  This is the simplest correct selection; allocation comes with the
  optimisation stage.

  Covered: i64 and i8 values, ptr for addresses, direct calls with up to six
  arguments.  Anything else raises EMirEmitUnsupported. }

interface

uses
  Classes, SysUtils, mir.types, mir.instr;

type
  EMirEmitUnsupported = class(Exception);

{ AId makes the function's local labels unique within the assembly file. }
procedure EmitX86_64(AFunc: TMirFunction; AId: Int; ALines: TStringList);

implementation

type
  TEmitter = class
  private
    FFunc: TMirFunction;
    FId: Int;
    FOut: TStringList;
    FFrame: Int;
    FSlotOfs: array of Int;       { per slot: offset from rbp }
    procedure Unsupported(const AWhat: string);
    procedure Ins(const AText: string);
    function Home(AReg: Int): string;
    function LabelOf(const ABlock: string): string;
    procedure CheckType(ATyp: TMirType);
    procedure LoadTo(AOperand: TMirOperand; const AReg: string);
    procedure StoreDest(AInstr: TMirInstr);
    procedure EmitBinary(AInstr: TMirInstr);
    procedure EmitCompare(AInstr: TMirInstr);
    procedure EmitCall(AInstr: TMirInstr);
    procedure EmitInstr(AInstr: TMirInstr);
  public
    constructor Create(AFunc: TMirFunction; AId: Int; ALines: TStringList);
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

constructor TEmitter.Create(AFunc: TMirFunction; AId: Int; ALines: TStringList);
begin
  FFunc := AFunc;
  FId := AId;
  FOut := ALines;
end;

procedure TEmitter.Unsupported(const AWhat: string);
begin
  raise EMirEmitUnsupported.Create(AWhat);
end;

procedure TEmitter.Ins(const AText: string);
begin
  FOut.Add(#9 + AText);
end;

function TEmitter.Home(AReg: Int): string;
begin
  Result := IntToStr(-8 * (AReg + 1)) + '(%rbp)';
end;

function TEmitter.LabelOf(const ABlock: string): string;
begin
  Result := '.Lmir' + IntToStr(FId) + '_' + ABlock;
end;

procedure TEmitter.CheckType(ATyp: TMirType);
begin
  if (ATyp <> mtI64) and (ATyp <> mtI8) and (ATyp <> mtPtr) then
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

procedure TEmitter.StoreDest(AInstr: TMirInstr);
begin
  if AInstr.Dest >= 0 then
  begin
    if AInstr.Typ = mtI8 then
      Ins('movzbq %al, %rax');
    Ins('movq %rax, ' + Home(AInstr.Dest));
  end;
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
    Unsupported(MirOpName(AInstr.Op));
  end;
  StoreDest(AInstr);
end;

procedure TEmitter.EmitCompare(AInstr: TMirInstr);
var
  CC: string;
begin
  LoadTo(AInstr.Arg(0), '%rax');
  LoadTo(AInstr.Arg(1), '%rcx');
  Ins('cmpq %rcx, %rax');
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
  I: Int;
begin
  if AInstr.Args.Count > 6 then
    Unsupported('call with more than six arguments');
  for I := 0 to AInstr.Args.Count - 1 do
    LoadTo(AInstr.Arg(I), ArgReg(I));
  Ins('callq ' + AInstr.Sym);
  if AInstr.Dest >= 0 then
  begin
    CheckType(AInstr.Typ);
    StoreDest(AInstr);
  end;
end;

procedure TEmitter.EmitInstr(AInstr: TMirInstr);
var
  I: Int;
begin
  if MirIsIntBinary(AInstr.Op) then
    EmitBinary(AInstr)
  else
    case AInstr.Op of
      moCopy:
        begin
          LoadTo(AInstr.Arg(0), '%rax');
          Ins('movq %rax, ' + Home(AInstr.Dest));
        end;
      moICmp:
        EmitCompare(AInstr);
      moCall:
        EmitCall(AInstr);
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
          if (AInstr.Typ <> mtI64) and (AInstr.Typ <> mtPtr) then
            Unsupported('load of ' + MirTypeName(AInstr.Typ));
          LoadTo(AInstr.Arg(0), '%rax');
          Ins('movq (%rax), %rax');
          Ins('movq %rax, ' + Home(AInstr.Dest));
        end;
      moStore:
        begin
          if (AInstr.Typ <> mtI64) and (AInstr.Typ <> mtPtr) then
            Unsupported('store of ' + MirTypeName(AInstr.Typ));
          LoadTo(AInstr.Arg(0), '%rax');
          LoadTo(AInstr.Arg(1), '%rcx');
          Ins('movq %rax, (%rcx)');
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
      moRet:
        begin
          if AInstr.Args.Count > 0 then
            LoadTo(AInstr.Arg(0), '%rax');
          Ins('movq %rbp, %rsp');
          Ins('popq %rbp');
          Ins('ret');
        end;
      moUnreachable:
        Ins('ud2');
    else
      Unsupported(MirOpName(AInstr.Op));
    end;
end;

procedure TEmitter.Run;
var
  I, J, Ofs: Int;
  S: TMirSlot;
  P: TMirParam;
  Blk: TMirBlock;
begin
  if FFunc.Params.Count > 6 then
    Unsupported('more than six parameters');
  Ofs := 8 * FFunc.RegCount;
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
  for I := 0 to FFunc.Params.Count - 1 do
  begin
    P := TMirParam(FFunc.Params.Items[I]);
    CheckType(P.Typ);
    if P.Typ = mtI8 then
    begin
      { Only the low byte of a Boolean argument is defined. }
      Ins('movq ' + ArgReg(I) + ', %rax');
      Ins('movzbq %al, %rax');
      Ins('movq %rax, ' + Home(P.Reg));
    end
    else
      Ins('movq ' + ArgReg(I) + ', ' + Home(P.Reg));
  end;
  for I := 0 to FFunc.Blocks.Count - 1 do
  begin
    Blk := FFunc.Block(I);
    FOut.Add(LabelOf(Blk.Name) + ':');
    for J := 0 to Blk.Instrs.Count - 1 do
      EmitInstr(Blk.Instr(J));
  end;
end;

procedure EmitX86_64(AFunc: TMirFunction; AId: Int; ALines: TStringList);
var
  E: TEmitter;
begin
  E := TEmitter.Create(AFunc, AId, ALines);
  try
    E.Run();
  finally
    E.Free();
  end;
end;

end.
