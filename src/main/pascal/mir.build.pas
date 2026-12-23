{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.build;

{ Builder for one function: the API the lowering uses.  It numbers the
  registers, tracks the block being filled, and returns the register each
  value-producing instruction defines. }

interface

uses
  Classes, SysUtils, contnrs, mir.types, mir.instr;

type
  TMirBuilder = class
  private
    FFunc: TMirFunction;
    FBlock: TMirBlock;
    FArmBlock: TMirBlock;       { where the calls that arm thread variables go }
    FArmPos: Int;
    FArmed: string;             { the nodes armed already, each between ';' }
    function Emit(AOp: TMirOp; ATyp: TMirType; AHasDest: Boolean): TMirInstr;
  public
    constructor Create(AFunc: TMirFunction);
    property Func: TMirFunction read FFunc;

    function NewReg: Int;
    function AddParam(ATyp: TMirType): Int;
    procedure AddSlot(const AName: string; ASize, AAlign: Int);
    { AIndex places the slot among the function's slots; -1 appends it. }
    procedure AddManagedSlot(const AName: string; AKind: TMirArcKind; AIndex: Int = -1);
    { A record of the frame's whose references (AFields, as TMirSlot.Fields
      has them) the frame owns. }
    procedure AddRecordSlot(const AName: string; ASize: Int; const AFields: string;
      AIndex: Int = -1);
    { Start a new block and make it current. }
    procedure StartBlock(const AName: string);

    { Operands.  The caller hands each to exactly one instruction. }
    function R(AReg: Int; ATyp: TMirType): TMirOperand;
    function Imm(AValue: Int64; ATyp: TMirType): TMirOperand;

    function Copy(ATyp: TMirType; AValue: TMirOperand): Int;
    { Assign to an existing register (the IR is not SSA). }
    procedure CopyTo(ADest: Int; ATyp: TMirType; AValue: TMirOperand);
    function Binary(AOp: TMirOp; ATyp: TMirType; ALeft, ARight: TMirOperand): Int;
    function Compare(AOp: TMirOp; ACond: TMirCond; ALeft, ARight: TMirOperand): Int;
    function Convert(AOp: TMirOp; ATo: TMirType; AValue: TMirOperand): Int;
    function Load(ATyp: TMirType; AAddr: TMirOperand): Int;
    procedure Store(ATyp: TMirType; AValue, AAddr: TMirOperand);
    function SlotAddr(const ASlot: string): Int;
    function SymAddr(const ASym: string): Int;
    { The address, in the running thread, of the thread variable ASym. }
    function TlsAddr(const ASym: string): Int;
    { ArmMark is called once the routine has set up what it was handed;
      ArmNode puts there, once for each node, the call that arms a thread
      variable holding a counted value.  Upstream arms on entry whatever
      the routine names, on any path. }
    procedure ArmMark;
    function ArmNode(const ANode: string): Boolean;
    { Puts there the clearing of a slot of the frame, so that it holds nil
      on every path.  False when the routine has no such place. }
    function ClearAtEntry(const ASlot: string): Boolean;
    { The 64-bit float the assembler reads in AText, as upstream hands its
      literals to it: the same text gives the same bits. }
    function FConst(const AText: string): Int;
    { Returns -1 for a void call. }
    function Call(const ASym: string; ATyp: TMirType;
      const AArgs: array of TMirOperand): Int;
    function CallInd(ACallee: TMirOperand; ATyp: TMirType;
      const AArgs: array of TMirOperand): Int;
    { Call with the operands of AArgs, which hands them over (pass a list
      that does not own its items). }
    function CallList(const ASym: string; ATyp: TMirType; AArgs: TObjectList): Int;
    function CallIndList(ACallee: TMirOperand; ATyp: TMirType; AArgs: TObjectList): Int;
    procedure Retain(AKind: TMirArcKind; AValue: TMirOperand);
    procedure Release(AKind: TMirArcKind; AValue: TMirOperand);
    procedure BoundsCheck(AIndex, ALength: TMirOperand);
    procedure Br(const ATarget: string);
    procedure TryBegin(const ASlot, ABody, AHandler: string);
    procedure CondBr(ACond: TMirOperand; const ATarget, AElse: string);
    procedure Ret(ATyp: TMirType; AValue: TMirOperand);
    { the two words of a result that comes back in two registers }
    procedure Ret2(ALo, AHi: TMirOperand);
    { the second word of the result of the call just made }
    function CallHi(ATyp: TMirType = mtI64): Int;
    procedure RetVoid;
    procedure Unreachable;
    procedure Line(ALine: Int);
  end;

implementation

constructor TMirBuilder.Create(AFunc: TMirFunction);
begin
  FFunc := AFunc;
  FBlock := nil;
end;

function TMirBuilder.NewReg: Int;
begin
  Result := FFunc.RegCount;
  FFunc.RegCount := FFunc.RegCount + 1;
end;

function TMirBuilder.AddParam(ATyp: TMirType): Int;
var
  P: TMirParam;
begin
  P := TMirParam.Create();
  P.Reg := NewReg();
  P.Typ := ATyp;
  FFunc.Params.Add(P);
  Result := P.Reg;
end;

procedure TMirBuilder.AddSlot(const AName: string; ASize, AAlign: Int);
var
  S: TMirSlot;
begin
  S := TMirSlot.Create();
  S.Name := AName;
  S.Size := ASize;
  S.Align := AAlign;
  FFunc.Slots.Add(S);
end;

procedure TMirBuilder.AddRecordSlot(const AName: string; ASize: Int; const AFields: string;
  AIndex: Int = -1);
var
  S: TMirSlot;
begin
  S := TMirSlot.Create();
  S.Name := AName;
  S.Size := ASize;
  S.Align := 8;
  S.Fields := AFields;
  if AIndex < 0 then
    FFunc.Slots.Add(S)
  else
    FFunc.Slots.Insert(AIndex, S);
end;

procedure TMirBuilder.AddManagedSlot(const AName: string; AKind: TMirArcKind; AIndex: Int);
var
  S: TMirSlot;
begin
  S := TMirSlot.Create();
  S.Name := AName;
  S.Size := 8;
  S.Align := 8;
  S.Managed := True;
  S.ArcKind := AKind;
  if AIndex < 0 then
    FFunc.Slots.Add(S)
  else
    FFunc.Slots.Insert(AIndex, S);
end;

procedure TMirBuilder.StartBlock(const AName: string);
begin
  FBlock := TMirBlock.Create(AName);
  FFunc.Blocks.Add(FBlock);
end;

function TMirBuilder.R(AReg: Int; ATyp: TMirType): TMirOperand;
begin
  Result := TMirOperand.Create();
  Result.IsReg := True;
  Result.Reg := AReg;
  Result.Typ := ATyp;
end;

function TMirBuilder.Imm(AValue: Int64; ATyp: TMirType): TMirOperand;
begin
  Result := TMirOperand.Create();
  Result.IsReg := False;
  Result.Value := AValue;
  Result.Typ := ATyp;
end;

function TMirBuilder.Emit(AOp: TMirOp; ATyp: TMirType; AHasDest: Boolean): TMirInstr;
begin
  if FBlock = nil then
    raise Exception.Create('TMirBuilder: no current block');
  Result := TMirInstr.Create(AOp);
  Result.Typ := ATyp;
  if AHasDest then
    Result.Dest := NewReg();
  FBlock.Instrs.Add(Result);
end;

function TMirBuilder.Copy(ATyp: TMirType; AValue: TMirOperand): Int;
var
  I: TMirInstr;
begin
  I := Emit(moCopy, ATyp, True);
  I.Args.Add(AValue);
  Result := I.Dest;
end;

procedure TMirBuilder.CopyTo(ADest: Int; ATyp: TMirType; AValue: TMirOperand);
var
  I: TMirInstr;
begin
  I := Emit(moCopy, ATyp, False);
  I.Dest := ADest;
  I.Args.Add(AValue);
end;

function TMirBuilder.Binary(AOp: TMirOp; ATyp: TMirType;
  ALeft, ARight: TMirOperand): Int;
var
  I: TMirInstr;
begin
  I := Emit(AOp, ATyp, True);
  I.Args.Add(ALeft);
  I.Args.Add(ARight);
  Result := I.Dest;
end;

function TMirBuilder.Compare(AOp: TMirOp; ACond: TMirCond;
  ALeft, ARight: TMirOperand): Int;
var
  I: TMirInstr;
begin
  I := Emit(AOp, mtI8, True);
  I.Cond := ACond;
  I.Args.Add(ALeft);
  I.Args.Add(ARight);
  Result := I.Dest;
end;

function TMirBuilder.Convert(AOp: TMirOp; ATo: TMirType; AValue: TMirOperand): Int;
var
  I: TMirInstr;
begin
  I := Emit(AOp, ATo, True);
  I.Args.Add(AValue);
  Result := I.Dest;
end;

function TMirBuilder.Load(ATyp: TMirType; AAddr: TMirOperand): Int;
var
  I: TMirInstr;
begin
  I := Emit(moLoad, ATyp, True);
  I.Args.Add(AAddr);
  Result := I.Dest;
end;

procedure TMirBuilder.Store(ATyp: TMirType; AValue, AAddr: TMirOperand);
var
  I: TMirInstr;
begin
  I := Emit(moStore, ATyp, False);
  I.Args.Add(AValue);
  I.Args.Add(AAddr);
end;

function TMirBuilder.SlotAddr(const ASlot: string): Int;
var
  I: TMirInstr;
begin
  I := Emit(moSlotAddr, mtPtr, True);
  I.Sym := ASlot;
  Result := I.Dest;
end;

function TMirBuilder.SymAddr(const ASym: string): Int;
var
  I: TMirInstr;
begin
  I := Emit(moSymAddr, mtPtr, True);
  I.Sym := ASym;
  Result := I.Dest;
end;

function TMirBuilder.TlsAddr(const ASym: string): Int;
var
  I: TMirInstr;
begin
  I := Emit(moTlsAddr, mtPtr, True);
  I.Sym := ASym;
  Result := I.Dest;
end;

procedure TMirBuilder.ArmMark;
begin
  FArmBlock := FBlock;
  FArmPos := FBlock.Instrs.Count;
end;

function TMirBuilder.ArmNode(const ANode: string): Boolean;
var
  A, C: TMirInstr;
begin
  if FArmBlock = nil then
    Exit(False);
  Result := True;
  if Pos(';' + ANode + ';', FArmed) >= 0 then
    Exit;
  FArmed := FArmed + ';' + ANode + ';';
  A := TMirInstr.Create(moSymAddr);
  A.Typ := mtPtr;
  A.Dest := NewReg();
  A.Sym := ANode;
  C := TMirInstr.Create(moCall);
  C.Typ := mtVoid;
  C.Sym := '_ThreadVarArm';
  C.Args.Add(R(A.Dest, mtPtr));
  FArmBlock.Instrs.Insert(FArmPos, A);
  FArmBlock.Instrs.Insert(FArmPos + 1, C);
  FArmPos := FArmPos + 2;
end;

function TMirBuilder.ClearAtEntry(const ASlot: string): Boolean;
var
  A, S: TMirInstr;
begin
  if FArmBlock = nil then
    Exit(False);
  Result := True;
  A := TMirInstr.Create(moSlotAddr);
  A.Typ := mtPtr;
  A.Dest := NewReg();
  A.Sym := ASlot;
  S := TMirInstr.Create(moStore);
  S.Typ := mtPtr;
  S.Args.Add(Imm(0, mtPtr));
  S.Args.Add(R(A.Dest, mtPtr));
  FArmBlock.Instrs.Insert(FArmPos, A);
  FArmBlock.Instrs.Insert(FArmPos + 1, S);
  FArmPos := FArmPos + 2;
end;

function TMirBuilder.FConst(const AText: string): Int;
var
  I: TMirInstr;
begin
  I := Emit(moFConst, mtF64, True);
  I.Sym := AText;
  Result := I.Dest;
end;

function TMirBuilder.Call(const ASym: string; ATyp: TMirType;
  const AArgs: array of TMirOperand): Int;
var
  I: TMirInstr;
  K: Int;
begin
  I := Emit(moCall, ATyp, ATyp <> mtVoid);
  I.Sym := ASym;
  for K := 0 to High(AArgs) do
    I.Args.Add(AArgs[K]);
  Result := I.Dest;
end;

function TMirBuilder.CallList(const ASym: string; ATyp: TMirType;
  AArgs: TObjectList): Int;
var
  I: TMirInstr;
  K: Int;
begin
  I := Emit(moCall, ATyp, ATyp <> mtVoid);
  I.Sym := ASym;
  for K := 0 to AArgs.Count - 1 do
    I.Args.Add(AArgs.Items[K]);
  Result := I.Dest;
end;

function TMirBuilder.CallIndList(ACallee: TMirOperand; ATyp: TMirType;
  AArgs: TObjectList): Int;
var
  I: TMirInstr;
  K: Int;
begin
  I := Emit(moCallInd, ATyp, ATyp <> mtVoid);
  I.Args.Add(ACallee);
  for K := 0 to AArgs.Count - 1 do
    I.Args.Add(AArgs.Items[K]);
  Result := I.Dest;
end;

function TMirBuilder.CallInd(ACallee: TMirOperand; ATyp: TMirType;
  const AArgs: array of TMirOperand): Int;
var
  I: TMirInstr;
  K: Int;
begin
  I := Emit(moCallInd, ATyp, ATyp <> mtVoid);
  I.Args.Add(ACallee);
  for K := 0 to High(AArgs) do
    I.Args.Add(AArgs[K]);
  Result := I.Dest;
end;

procedure TMirBuilder.Retain(AKind: TMirArcKind; AValue: TMirOperand);
var
  I: TMirInstr;
begin
  I := Emit(moRetain, mtVoid, False);
  I.ArcKind := AKind;
  I.Args.Add(AValue);
end;

procedure TMirBuilder.Release(AKind: TMirArcKind; AValue: TMirOperand);
var
  I: TMirInstr;
begin
  I := Emit(moRelease, mtVoid, False);
  I.ArcKind := AKind;
  I.Args.Add(AValue);
end;

procedure TMirBuilder.BoundsCheck(AIndex, ALength: TMirOperand);
var
  I: TMirInstr;
begin
  I := Emit(moBoundsCheck, AIndex.Typ, False);
  I.Args.Add(AIndex);
  I.Args.Add(ALength);
end;

procedure TMirBuilder.Br(const ATarget: string);
var
  I: TMirInstr;
begin
  I := Emit(moBr, mtVoid, False);
  I.Target := ATarget;
end;

procedure TMirBuilder.TryBegin(const ASlot, ABody, AHandler: string);
var
  I: TMirInstr;
begin
  I := Emit(moTry, mtVoid, False);
  I.Sym := ASlot;
  I.Target := ABody;
  I.ElseTarget := AHandler;
end;

procedure TMirBuilder.CondBr(ACond: TMirOperand; const ATarget, AElse: string);
var
  I: TMirInstr;
begin
  I := Emit(moCondBr, mtVoid, False);
  I.Args.Add(ACond);
  I.Target := ATarget;
  I.ElseTarget := AElse;
end;

procedure TMirBuilder.Ret(ATyp: TMirType; AValue: TMirOperand);
var
  I: TMirInstr;
begin
  I := Emit(moRet, ATyp, False);
  I.Args.Add(AValue);
end;

procedure TMirBuilder.Ret2(ALo, AHi: TMirOperand);
var
  I: TMirInstr;
begin
  I := Emit(moRet, ALo.Typ, False);
  I.Args.Add(ALo);
  I.Args.Add(AHi);
end;

function TMirBuilder.CallHi(ATyp: TMirType = mtI64): Int;
begin
  Result := Emit(moCallHi, ATyp, True).Dest;
end;

procedure TMirBuilder.RetVoid;
begin
  Emit(moRet, mtVoid, False);
end;

procedure TMirBuilder.Line(ALine: Int);
var
  I: TMirInstr;
begin
  I := Emit(moLine, mtVoid, False);
  I.Args.Add(Imm(ALine, mtI64));
end;

procedure TMirBuilder.Unreachable;
begin
  Emit(moUnreachable, mtVoid, False);
end;

end.
