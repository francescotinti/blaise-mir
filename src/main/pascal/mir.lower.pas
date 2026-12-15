{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.lower;

(* Lowers one analysed routine from the upstream AST to the IR.

  Coverage grows construct by construct.  A routine that uses anything not
  covered raises EMirUnsupported, naming the construct, and the caller leaves
  that routine to the upstream backend.  Covered today:

    * standalone routines (not methods, nested or generic) with up to six
      parameters;
    * values of the integer types of every width, enumerations, Boolean,
      unmanaged pointers, class references and strings, as parameters (by
      value, const, var or out), locals and results;
    * assignment, if, while, repeat, for, case, Exit, Break, Continue,
      begin..end, Inc and Dec;
    * integer arithmetic including div, mod and the shifts, comparisons,
      short-circuit Boolean operators, Ord and casts between integer types;
    * direct calls passing arguments by value.

  Integer semantics follow the upstream backends ("Integer expression width"
  in upstream's docs/language-rationale.adoc): an integer expression is
  computed at 64 bits; a value is brought back to its type's width when it is
  stored, when it is a 32-bit shift, and when a comparison mixes a narrow
  operand with a 64-bit one.  A comparison of two narrow operands looks at
  their low 32 bits only.

  A by-value variable of an unmanaged type is a register, since nothing
  covered takes its address, and holds its value extended from the
  variable's type.  Locals and Result start at zero, as the language requires
  (ADR-0102).

  Reference counting follows the upstream backends.  A class reference or a
  string the routine keeps lives in a managed slot of the frame: a by-value
  parameter is retained on entry and released on exit, a local is released
  on exit, and Result is handed to the caller.  Storing a borrowed value
  (a variable, a const parameter) retains it; storing the result of a call
  takes over the reference the call returned.  Either way the value stored
  before is released.  A call's result passed straight on as an argument is
  kept in a managed slot of its own across the call that uses it and
  released right after, so an exception in that call does not leak it. *)

interface

uses
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen,
  mir.types, mir.instr, mir.build;

type
  EMirUnsupported = class(Exception);

{ The caller owns the result.  Raises EMirUnsupported. }
function LowerRoutine(ADecl: TMethodDecl): TMirFunction;

{ The assembly symbol of a routine, as the upstream backend names it. }
function MirRoutineSymbol(ADecl: TMethodDecl): string;

implementation

type
  TValKind = (vkNone, vkInt, vkBool, vkPtr);

  TLocal = class
  public
    Reg: Int;            { the value, or its address when ByRef }
    Desc: TTypeDesc;     { not owned }
    ByRef: Boolean;
    Slot: string;        { the managed slot that holds the value; '' for none }
  end;

  TLowering = class
  private
    FDecl: TMethodDecl;
    FFunc: TMirFunction;
    B: TMirBuilder;
    FVarNames: TStringList;       { lower-case; index parallels FVars }
    FVars: TObjectList;           { of TLocal, owned }
    FBreakTo: TStringList;        { stacks of block names, innermost last }
    FContinueTo: TStringList;
    FLabels: Int;
    FOpen: Boolean;               { the current block has no terminator yet }
    FOwned: Boolean;              { the value LowerExpr just returned is a
                                    reference this routine must release or
                                    hand on }
    FTemps: Int;
    procedure Unsupported(const AWhat: string);
    function ValueType(AType: TTypeDesc; const AWhat: string): TMirType;
    function OwnedType(AType: TTypeDesc; const AWhat: string): TMirType;
    procedure CheckSignature(ADecl: TMethodDecl; AIsCallee: Boolean);
    function NewLabel(const ABase: string): string;
    procedure StartBlock(const AName: string);
    procedure Jump(const ATarget: string);
    procedure Branch(ACond: TMirOperand; const AThen, AElse: string);
    function AddVar(const AName: string; AReg: Int; ADesc: TTypeDesc; AByRef: Boolean): TLocal;
    function FindVar(const AName: string): TLocal;
    function Narrow(AValue: TMirOperand; AType: TTypeDesc): TMirOperand;
    function Low32(AValue: TMirOperand): TMirOperand;
    function Dup(AValue: TMirOperand): TMirOperand;
    function AddrOf(AVar: TLocal): TMirOperand;
    function SlotValue(const ASlot: string): TMirOperand;
    procedure StoreManaged(AAddr: TMirOperand; AKind: TMirArcKind; AValue: TMirOperand;
      AOwned: Boolean);
    function ReadVar(AVar: TLocal): TMirOperand;
    procedure WriteVar(AVar: TLocal; AValue: TMirOperand; AOwned: Boolean;
      const AWhat: string);
    function LowerCall(ADecl: TMethodDecl; AArgs: TObjectList; const AName: string): TMirOperand;
    function LowerCompare(AExpr: TBinaryExpr): TMirOperand;
    function LowerShortCircuit(AExpr: TBinaryExpr): TMirOperand;
    function LowerDivision(AExpr: TBinaryExpr; L, R: TMirOperand): TMirOperand;
    function LowerBinary(AExpr: TBinaryExpr): TMirOperand;
    function LowerFuncCall(ACall: TFuncCallExpr): TMirOperand;
    function LowerExpr(AExpr: TASTExpr): TMirOperand;
    function LowerInt(AExpr: TASTExpr; const AWhat: string): TMirOperand;
    function LowerCondition(AExpr: TASTExpr): TMirOperand;
    procedure LowerAssignment(AStmt: TAssignment);
    procedure LowerIncDec(ACall: TProcCall; AIsInc: Boolean);
    procedure LowerFor(AStmt: TForStmt);
    procedure LowerCaseStmt(AStmt: TCaseStmt);
    procedure LowerStmt(AStmt: TASTStmt);
    procedure LowerStmts(AStmts: TObjectList);
  public
    constructor Create(ADecl: TMethodDecl);
    destructor Destroy; override;
    function Run: TMirFunction;
  end;

function MirRoutineSymbol(ADecl: TMethodDecl): string;
begin
  if ADecl.IsExternal and (ADecl.ExternalName <> '') then
    Result := ADecl.ExternalName
  else if ADecl.ResolvedEmitName <> '' then
    Result := CodegenMangle(ADecl.ResolvedEmitName)
  else
    Result := CodegenMangle(ADecl.Name);
end;

function KindOf(AType: TTypeDesc): TValKind;
begin
  Result := vkNone;
  if AType = nil then
    Exit;
  case AType.Kind of
    tyInteger, tyInt64, tyUInt32, tyUInt64, tySmallInt, tyWord, tyByte, tyInt8, tyEnum:
      Result := vkInt;
    tyBoolean:
      Result := vkBool;
    tyPointer, tyNil, tyClass, tyString:
      Result := vkPtr;
  end;
end;

{ A value the frame owns a reference to once it is stored. }
function IsManaged(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and ((AType.Kind = tyClass) or (AType.Kind = tyString));
end;

function ArcKindOf(AType: TTypeDesc): TMirArcKind;
begin
  if AType.Kind = tyString then
    Result := akString
  else
    Result := akClass;
end;

function ByteSizeOf(AType: TTypeDesc): Int;
begin
  case AType.Kind of
    tyByte, tyInt8, tyBoolean:
      Result := 1;
    tySmallInt, tyWord:
      Result := 2;
    tyInteger, tyUInt32, tyEnum:
      Result := 4;
  else
    Result := 8;
  end;
end;

function IsUnsignedType(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and
    (AType.Kind in [tyByte, tyBoolean, tyWord, tyUInt32, tyUInt64, tyEnum, tySet]);
end;

function IsWideType(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and
    (AType.Kind in [tyInt64, tyUInt64, tyClass, tyPointer, tyInterface, tyString,
                    tyDynArray, tyProcedural]);
end;

function IsNarrowInt(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and
    (AType.Kind in [tyInteger, tyUInt32, tySmallInt, tyWord, tyInt8, tyByte]);
end;

function Is32BitType(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and ((AType.Kind = tyInteger) or (AType.Kind = tyUInt32));
end;

function StorageType(AType: TTypeDesc): TMirType;
begin
  if KindOf(AType) = vkPtr then
    Exit(mtPtr);
  case ByteSizeOf(AType) of
    1: Result := mtI8;
    2: Result := mtI16;
    4: Result := mtI32;
  else
    Result := mtI64;
  end;
end;

{ AValue brought to a width of ABytes and extended back to 64 bits. }
function WrapConst(AValue: Int64; ABytes: Int; AUnsigned: Boolean): Int64;
var
  Span, Low: Int64;
begin
  if ABytes >= 8 then
    Exit(AValue);
  if ABytes = 1 then
    Span := 256
  else if ABytes = 2 then
    Span := 65536
  else
    Span := 4294967296;
  Low := AValue and (Span - 1);
  if (not AUnsigned) and (Low >= Span div 2) then
    Low := Low - Span;
  Result := Low;
end;

constructor TLowering.Create(ADecl: TMethodDecl);
begin
  FDecl := ADecl;
  FVarNames := TStringList.Create();
  FVars := TObjectList.Create(True);
  FBreakTo := TStringList.Create();
  FContinueTo := TStringList.Create();
  FLabels := 0;
  FOpen := False;
end;

destructor TLowering.Destroy;
begin
  FContinueTo.Free();
  FBreakTo.Free();
  FVars.Free();
  FVarNames.Free();
  B.Free();
  inherited Destroy();
end;

procedure TLowering.Unsupported(const AWhat: string);
begin
  raise EMirUnsupported.Create(AWhat);
end;

function TLowering.ValueType(AType: TTypeDesc; const AWhat: string): TMirType;
begin
  Result := mtVoid;
  case KindOf(AType) of
    vkInt:  Result := mtI64;
    vkBool: Result := mtI8;
    vkPtr:  Result := mtPtr;
  else
    if AType = nil then
      Unsupported(AWhat + ' with no resolved type')
    else
      Unsupported(AWhat + ' of type ' + AType.Name);
  end;
end;

{ The type of a value the routine stores or returns. }
function TLowering.OwnedType(AType: TTypeDesc; const AWhat: string): TMirType;
begin
  Result := ValueType(AType, AWhat);
end;

procedure TLowering.CheckSignature(ADecl: TMethodDecl; AIsCallee: Boolean);
var
  I: Int;
  P: TMethodParam;
begin
  if ADecl.OwnerTypeName <> '' then
    Unsupported('method ' + ADecl.OwnerTypeName + '.' + ADecl.Name);
  if (ADecl.TypeParams <> nil) or (ADecl.OwnerTypeParams <> nil) then
    Unsupported('generic routine ' + ADecl.Name);
  if ADecl.IsVarArgs or ADecl.IsExternal then
    Unsupported('external routine ' + ADecl.Name);
  if (ADecl.EnclosingDecl <> nil) or ADecl.IsAnonThunk or
     ((ADecl.CapturedVars <> nil) and (ADecl.CapturedVars.Count > 0)) then
    Unsupported('nested routine or closure ' + ADecl.Name);
  if ADecl.Params.Count > 6 then
    Unsupported('more than six parameters in ' + ADecl.Name);
  for I := 0 to ADecl.Params.Count - 1 do
  begin
    P := TMethodParam(ADecl.Params.Items[I]);
    if P.IsOpenArray then
      Unsupported('open-array parameter ' + P.ParamName);
    if P.IsVarParam or P.IsOutParam then
    begin
      if AIsCallee then
        Unsupported('argument passed by reference to ' + ADecl.Name);
      OwnedType(P.ResolvedType, 'var parameter ' + P.ParamName);
    end
    else if P.IsConstParam or AIsCallee then
      { a const parameter is borrowed; a by-value one is the callee's to
        retain, so the caller of either passes the bare value }
      ValueType(P.ResolvedType, 'parameter ' + P.ParamName)
    else
      OwnedType(P.ResolvedType, 'parameter ' + P.ParamName);
  end;
  if ADecl.ResolvedReturnType <> nil then
    OwnedType(ADecl.ResolvedReturnType, 'result');
end;

function TLowering.NewLabel(const ABase: string): string;
begin
  Inc(FLabels);
  Result := ABase + IntToStr(FLabels);
end;

procedure TLowering.StartBlock(const AName: string);
begin
  B.StartBlock(AName);
  FOpen := True;
end;

{ Code after Exit, Break or Continue is unreachable but must still be
  lowered into a well-formed block. }
procedure TLowering.Jump(const ATarget: string);
begin
  if not FOpen then
    StartBlock(NewLabel('dead'));
  B.Br(ATarget);
  FOpen := False;
end;

procedure TLowering.Branch(ACond: TMirOperand; const AThen, AElse: string);
begin
  B.CondBr(ACond, AThen, AElse);
  FOpen := False;
end;

function TLowering.AddVar(const AName: string; AReg: Int; ADesc: TTypeDesc;
  AByRef: Boolean): TLocal;
begin
  Result := TLocal.Create();
  Result.Reg := AReg;
  Result.Desc := ADesc;
  Result.ByRef := AByRef;
  FVarNames.Add(LowerCase(AName));
  FVars.Add(Result);
end;

function TLowering.FindVar(const AName: string): TLocal;
var
  I: Int;
begin
  I := FVarNames.IndexOf(LowerCase(AName));
  if I < 0 then
    Result := nil
  else
    Result := TLocal(FVars.Items[I]);
end;

{ An integer value brought to the width of AType and extended back to 64
  bits by the type's signedness: what the value is once stored in an AType. }
function TLowering.Narrow(AValue: TMirOperand; AType: TTypeDesc): TMirOperand;
var
  Small: TMirType;
  T: Int;
begin
  if (KindOf(AType) <> vkInt) or (ByteSizeOf(AType) = 8) then
    Exit(AValue);
  if not AValue.IsReg then
    Exit(B.Imm(WrapConst(AValue.Value, ByteSizeOf(AType), IsUnsignedType(AType)), mtI64));
  Small := StorageType(AType);
  T := B.Convert(moTrunc, Small, AValue);
  if IsUnsignedType(AType) then
    Result := B.R(B.Convert(moZExt, mtI64, B.R(T, Small)), mtI64)
  else
    Result := B.R(B.Convert(moSExt, mtI64, B.R(T, Small)), mtI64);
end;

function TLowering.Low32(AValue: TMirOperand): TMirOperand;
begin
  if AValue.IsReg then
    Result := B.R(B.Convert(moTrunc, mtI32, AValue), mtI32)
  else
    Result := B.Imm(WrapConst(AValue.Value, 4, False), mtI32);
end;

function TLowering.Dup(AValue: TMirOperand): TMirOperand;
begin
  if AValue.IsReg then
    Result := B.R(AValue.Reg, AValue.Typ)
  else
    Result := B.Imm(AValue.Value, AValue.Typ);
end;

function TLowering.AddrOf(AVar: TLocal): TMirOperand;
begin
  if AVar.Slot <> '' then
    Result := B.R(B.SlotAddr(AVar.Slot), mtPtr)
  else
    Result := B.R(AVar.Reg, mtPtr);
end;

function TLowering.SlotValue(const ASlot: string): TMirOperand;
begin
  Result := B.R(B.Load(mtPtr, B.R(B.SlotAddr(ASlot), mtPtr)), mtPtr);
end;

{ Stores a reference where the frame, or a caller's variable, owns one: the
  new value is retained unless the routine already owns it (nil needs
  nothing), then the value stored before is released. }
procedure TLowering.StoreManaged(AAddr: TMirOperand; AKind: TMirArcKind;
  AValue: TMirOperand; AOwned: Boolean);
var
  Old: Int;
begin
  if AValue.IsReg and (not AOwned) then
    B.Retain(AKind, Dup(AValue));
  Old := B.Load(mtPtr, Dup(AAddr));
  B.Release(AKind, B.R(Old, mtPtr));
  B.Store(mtPtr, AValue, AAddr);
end;

function TLowering.ReadVar(AVar: TLocal): TMirOperand;
var
  Stored: TMirType;
  V: Int;
begin
  if AVar.Slot <> '' then
    Exit(SlotValue(AVar.Slot));
  if not AVar.ByRef then
    Exit(B.R(AVar.Reg, ValueType(AVar.Desc, 'variable')));
  Stored := StorageType(AVar.Desc);
  V := B.Load(Stored, B.R(AVar.Reg, mtPtr));
  if (KindOf(AVar.Desc) <> vkInt) or (Stored = mtI64) then
    Result := B.R(V, Stored)
  else if IsUnsignedType(AVar.Desc) then
    Result := B.R(B.Convert(moZExt, mtI64, B.R(V, Stored)), mtI64)
  else
    Result := B.R(B.Convert(moSExt, mtI64, B.R(V, Stored)), mtI64);
end;

procedure TLowering.WriteVar(AVar: TLocal; AValue: TMirOperand; AOwned: Boolean;
  const AWhat: string);
var
  Want, Stored: TMirType;
begin
  Want := ValueType(AVar.Desc, AWhat);
  if AValue.Typ <> Want then
    Unsupported(AWhat + ' with a conversion from ' + MirTypeName(AValue.Typ) +
      ' to ' + MirTypeName(Want));
  if IsManaged(AVar.Desc) then
  begin
    if (AVar.Slot = '') and (not AVar.ByRef) then
      Unsupported(AWhat + ' to a const parameter');
    StoreManaged(AddrOf(AVar), ArcKindOf(AVar.Desc), AValue, AOwned);
    Exit;
  end;
  if not AVar.ByRef then
  begin
    B.CopyTo(AVar.Reg, Want, Narrow(AValue, AVar.Desc));
    Exit;
  end;
  Stored := StorageType(AVar.Desc);
  if Stored = Want then
    B.Store(Stored, AValue, B.R(AVar.Reg, mtPtr))
  else if AValue.IsReg then
    B.Store(Stored, B.R(B.Convert(moTrunc, Stored, AValue), Stored), B.R(AVar.Reg, mtPtr))
  else
    B.Store(Stored, B.Imm(WrapConst(AValue.Value, ByteSizeOf(AVar.Desc), False), Stored),
      B.R(AVar.Reg, mtPtr));
end;

{ Returns nil for a procedure. }
function TLowering.LowerCall(ADecl: TMethodDecl; AArgs: TObjectList;
  const AName: string): TMirOperand;
var
  Ops: TObjectList;
  Temps: TStringList;
  TempKinds: array of TMirArcKind;
  I, Reg, T: Int;
  Op, Addr: TMirOperand;
  Want, Ret: TMirType;
  ArgType: TTypeDesc;
  Slot: string;
begin
  Result := nil;
  if ADecl = nil then
    Unsupported('call to built-in or unresolved routine ' + AName);
  CheckSignature(ADecl, True);
  if AArgs.Count <> ADecl.Params.Count then
    Unsupported('call to ' + AName + ' relying on default arguments');
  Ops := TObjectList.Create(False);
  Temps := TStringList.Create();
  try
    for I := 0 to AArgs.Count - 1 do
    begin
      Op := LowerExpr(TASTExpr(AArgs.Items[I]));
      Want := ValueType(TMethodParam(ADecl.Params.Items[I]).ResolvedType, 'argument');
      if Op.Typ <> Want then
        Unsupported('argument conversion in a call to ' + AName);
      if FOwned then
      begin
        { a reference this routine owns only until the call returns }
        ArgType := TASTExpr(AArgs.Items[I]).ResolvedType;
        if not IsManaged(ArgType) then
          Unsupported('owned argument of type ' + ArgType.Name);
        { ahead of the variables' slots: an unwinding exception releases
          the temporaries of the abandoned call first, as upstream does }
        Slot := 'tmp' + IntToStr(FTemps + 1);
        B.AddManagedSlot(Slot, ArcKindOf(ArgType), FTemps);
        Inc(FTemps);
        B.Store(mtPtr, Dup(Op), B.R(B.SlotAddr(Slot), mtPtr));
        Temps.Add(Slot);
        SetLength(TempKinds, Temps.Count);
        TempKinds[Temps.Count - 1] := ArcKindOf(ArgType);
      end;
      Ops.Add(Op);
    end;
    Ret := mtVoid;
    if ADecl.ResolvedReturnType <> nil then
      Ret := OwnedType(ADecl.ResolvedReturnType, 'result');
    Reg := B.CallList(MirRoutineSymbol(ADecl), Ret, Ops);
    for I := 0 to Temps.Count - 1 do
    begin
      { emptied before the release, so that a destructor that raises does
        not have the unwinder release the value again }
      Addr := B.R(B.SlotAddr(Temps.Strings[I]), mtPtr);
      T := B.Load(mtPtr, Addr);
      B.Store(mtPtr, B.Imm(0, mtPtr), Dup(Addr));
      B.Release(TempKinds[I], B.R(T, mtPtr));
    end;
    if Ret <> mtVoid then
      Result := Narrow(B.R(Reg, Ret), ADecl.ResolvedReturnType);
  finally
    Temps.Free();
    Ops.Free();
  end;
end;

{ A comparison is made at 64 bits when either operand is 64 bits wide, with
  a narrow operand brought to its own type first; otherwise it looks at the
  low 32 bits of both.  It is unsigned when either operand is. }
function TLowering.LowerCompare(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
  LT, RT: TTypeDesc;
  Cond: TMirCond;
  Unsigned: Boolean;
begin
  LT := AExpr.Left.ResolvedType;
  RT := AExpr.Right.ResolvedType;
  L := LowerExpr(AExpr.Left);
  if FOwned then
    Unsupported('comparison of a call''s managed result');
  R := LowerExpr(AExpr.Right);
  if FOwned then
    Unsupported('comparison of a call''s managed result');
  if L.Typ <> R.Typ then
    Unsupported('comparison of operands of different kinds');
  if (LT = nil) or (RT = nil) or (LT.Kind = tyString) or (RT.Kind = tyString) then
    Unsupported('comparison of strings');
  Unsigned := IsUnsignedType(LT) or IsUnsignedType(RT) or
    (LT.Kind in [tyPointer, tyClass, tyInterface, tyString, tyDynArray, tyProcedural]);
  case AExpr.Op of
    boEQ: Cond := mcEq;
    boNE: Cond := mcNe;
    boLT: if Unsigned then Cond := mcULt else Cond := mcSLt;
    boGT: if Unsigned then Cond := mcUGt else Cond := mcSGt;
    boLE: if Unsigned then Cond := mcULe else Cond := mcSLe;
  else
    if Unsigned then Cond := mcUGe else Cond := mcSGe;
  end;
  if L.Typ = mtI64 then
  begin
    if IsWideType(LT) or IsWideType(RT) then
    begin
      if IsNarrowInt(LT) then
        L := Narrow(L, LT);
      if R.IsReg and IsNarrowInt(RT) then
        R := Narrow(R, RT);
    end
    else
    begin
      L := Low32(L);
      R := Low32(R);
    end;
  end;
  Result := B.R(B.Compare(moICmp, Cond, L, R), mtI8);
end;

{ and / or between Booleans: the right operand is evaluated only when the
  left one does not already decide the result. }
function TLowering.LowerShortCircuit(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
  Res: Int;
  More, Done: string;
begin
  L := LowerExpr(AExpr.Left);
  if L.Typ <> mtI8 then
    Unsupported('Boolean operator on a non-Boolean');
  Res := B.Copy(mtI8, L);
  More := NewLabel('rhs');
  Done := NewLabel('sc');
  if AExpr.Op = boAnd then
    Branch(B.R(Res, mtI8), More, Done)
  else
    Branch(B.R(Res, mtI8), Done, More);
  StartBlock(More);
  R := LowerExpr(AExpr.Right);
  if R.Typ <> mtI8 then
    Unsupported('Boolean operator on a non-Boolean');
  B.CopyTo(Res, mtI8, R);
  Jump(Done);
  StartBlock(Done);
  Result := B.R(Res, mtI8);
end;

{ div and mod: a zero divisor goes to the runtime, which raises EDivByZero or
  ends the program (ADR-0035) and does not return. }
function TLowering.LowerDivision(AExpr: TBinaryExpr; L, R: TMirOperand): TMirOperand;
var
  Ok, Zero: string;
  Op: TMirOp;
  C: Int;
begin
  if R.IsReg or (R.Value = 0) then
  begin
    Ok := NewLabel('divok');
    Zero := NewLabel('divzero');
    C := B.Compare(moICmp, mcNe, Dup(R), B.Imm(0, mtI64));
    Branch(B.R(C, mtI8), Ok, Zero);
    StartBlock(Zero);
    B.Call('_DivByZero', mtVoid, []);
    B.Unreachable();
    FOpen := False;
    StartBlock(Ok);
  end;
  if IsUnsignedType(AExpr.ResolvedType) then
  begin
    if AExpr.Op = boDiv then Op := moUDiv else Op := moURem;
  end
  else
  begin
    if AExpr.Op = boDiv then Op := moSDiv else Op := moSRem;
  end;
  Result := B.R(B.Binary(Op, mtI64, L, R), mtI64);
end;

function TLowering.LowerBinary(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
  Op: TMirOp;
  Narrow32: Boolean;
begin
  Result := nil;
  if AExpr.LoweredCall <> nil then
    Unsupported('overloaded operator');
  if AExpr.Op in [boEQ, boNE, boLT, boGT, boLE, boGE] then
    Exit(LowerCompare(AExpr));
  if ((AExpr.Op = boAnd) or (AExpr.Op = boOr)) and
     ((AExpr.ResolvedType = nil) or (not AExpr.ResolvedType.IsNumeric())) then
    Exit(LowerShortCircuit(AExpr));
  if not (AExpr.Op in [boAdd, boSub, boMul, boDiv, boMod, boAnd, boOr, boXor,
                       boShl, boShr, boSar]) then
    Unsupported('binary operator ' + IntToStr(Ord(AExpr.Op)));
  L := LowerExpr(AExpr.Left);
  R := LowerExpr(AExpr.Right);
  if (L.Typ = mtI8) and (R.Typ = mtI8) and (AExpr.Op = boXor) then
    Exit(B.R(B.Binary(moXor, mtI8, L, R), mtI8));
  if (L.Typ <> mtI64) or (R.Typ <> mtI64) or (KindOf(AExpr.ResolvedType) <> vkInt) then
    Unsupported('arithmetic on a non-integer');
  Narrow32 := Is32BitType(AExpr.ResolvedType);
  case AExpr.Op of
    boDiv, boMod:
      Result := LowerDivision(AExpr, L, R);
    boShl:
      begin
        Result := B.R(B.Binary(moShl, mtI64, L, R), mtI64);
        if Narrow32 then
          Result := Narrow(Result, AExpr.ResolvedType);
      end;
    boShr:
      begin
        { logical at the operand's width: a 32-bit value drops its sign
          extension first }
        if Narrow32 then
          L := B.R(B.Convert(moZExt, mtI64, Low32(L)), mtI64);
        Result := B.R(B.Binary(moLShr, mtI64, L, R), mtI64);
        if Narrow32 then
          Result := Narrow(Result, AExpr.ResolvedType);
      end;
    boSar:
      begin
        if Narrow32 then
          L := Narrow(L, AExpr.ResolvedType);
        Result := B.R(B.Binary(moAShr, mtI64, L, R), mtI64);
        if Narrow32 then
          Result := Narrow(Result, AExpr.ResolvedType);
      end;
  else
    case AExpr.Op of
      boAdd: Op := moAdd;
      boSub: Op := moSub;
      boMul: Op := moMul;
      boAnd: Op := moAnd;
      boOr:  Op := moOr;
    else
      Op := moXor;
    end;
    Result := B.R(B.Binary(Op, mtI64, L, R), mtI64);
  end;
end;

function TLowering.LowerFuncCall(ACall: TFuncCallExpr): TMirOperand;
var
  Arg: TMirOperand;
  ArgType: TTypeDesc;
begin
  Result := nil;
  if (ACall.LoweredCall <> nil) or ACall.IsIndirectCall or ACall.IsImplicitSelfMethod or
     ACall.IsProcFieldCall or ACall.IsIntfConversion or ACall.IsBuiltinHasClassAttr or
     (ACall.AttrRTTIBuiltin <> '') then
    Unsupported('indirect or method call ' + ACall.Name);
  if ACall.ResolvedDecl <> nil then
  begin
    Result := LowerCall(TMethodDecl(ACall.ResolvedDecl), ACall.Args, ACall.Name);
    if Result = nil then
      Unsupported('procedure ' + ACall.Name + ' used as a value');
    Exit;
  end;
  if ACall.ResolvesToUserRoutine or (ACall.Args.Count <> 1) then
    Unsupported('call to built-in or unresolved routine ' + ACall.Name);
  ArgType := TASTExpr(ACall.Args.Items[0]).ResolvedType;
  if ACall.IsTypeCast then
  begin
    { a cast between integer types re-extends the value from the target }
    if (KindOf(ArgType) <> vkInt) or (KindOf(ACall.ResolvedType) <> vkInt) then
      Unsupported('cast to ' + ACall.Name);
    Result := Narrow(LowerExpr(TASTExpr(ACall.Args.Items[0])), ACall.ResolvedType);
  end
  else if SameText(ACall.Name, 'Ord') then
  begin
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if (ArgType <> nil) and (ArgType.Kind = tyBoolean) and (Arg.Typ = mtI8) then
      Result := B.R(B.Convert(moZExt, mtI64, Arg), mtI64)
    else if (ArgType <> nil) and (ArgType.Kind = tyEnum) and (Arg.Typ = mtI64) then
    begin
      { an enumeration's ordinal may be negative }
      if Arg.IsReg then
        Result := B.R(B.Convert(moSExt, mtI64, Low32(Arg)), mtI64)
      else
        Result := B.Imm(WrapConst(Arg.Value, 4, False), mtI64);
    end
    else if (KindOf(ArgType) = vkInt) and (Arg.Typ = mtI64) then
      Result := Narrow(Arg, ArgType)
    else
      Unsupported('Ord of a non-ordinal');
  end
  else
    Unsupported('call to built-in or unresolved routine ' + ACall.Name);
end;

function TLowering.LowerExpr(AExpr: TASTExpr): TMirOperand;
var
  V: TLocal;
  Id: TIdentExpr;
  Inner: TMirOperand;
  Owned: Boolean;
begin
  Result := nil;
  Owned := False;
  if AExpr is TIntLiteral then
  begin
    if (AExpr.ResolvedType <> nil) and (KindOf(AExpr.ResolvedType) <> vkInt) then
      Unsupported('integer literal of type ' + AExpr.ResolvedType.Name);
    Result := B.Imm(TIntLiteral(AExpr).Value, mtI64);
  end
  else if AExpr is TNilLiteral then
    Result := B.Imm(0, mtPtr)
  else if AExpr is TIdentExpr then
  begin
    Id := TIdentExpr(AExpr);
    if Id.LoweredExpr <> nil then
      Unsupported('property read ' + Id.Name);
    if Id.IsConstant then
    begin
      if KindOf(Id.ResolvedType) = vkBool then
        Result := B.Imm(Id.ConstValue, mtI8)
      else if KindOf(Id.ResolvedType) = vkInt then
        Result := B.Imm(Id.ConstValue, mtI64)
      else
        Unsupported('constant ' + Id.Name);
    end
    else
    begin
      V := FindVar(Id.Name);
      if (V = nil) or Id.IsGlobal or Id.IsImplicitSelf or Id.IsImplicitSelfMethod or
         Id.IsMetaclassRef or (Id.QualifierUnit <> '') then
        Unsupported('identifier ' + Id.Name + ' that is not a local or parameter');
      Result := ReadVar(V);
    end;
  end
  else if AExpr is TBinaryExpr then
    Result := LowerBinary(TBinaryExpr(AExpr))
  else if AExpr is TNotExpr then
  begin
    Inner := LowerExpr(TNotExpr(AExpr).Expr);
    if Inner.Typ = mtI8 then
      Result := B.R(B.Binary(moXor, mtI8, Inner, B.Imm(1, mtI8)), mtI8)
    else if (Inner.Typ = mtI64) and (KindOf(AExpr.ResolvedType) = vkInt) then
      { not keeps its operand's type }
      Result := Narrow(B.R(B.Binary(moXor, mtI64, Inner, B.Imm(-1, mtI64)), mtI64),
        AExpr.ResolvedType)
    else
      Unsupported('not on a non-integer');
  end
  else if AExpr is TNegExpr then
  begin
    if TNegExpr(AExpr).LoweredCall <> nil then
      Unsupported('overloaded operator');
    Inner := LowerInt(TNegExpr(AExpr).Expr, 'negation');
    Result := B.R(B.Binary(moSub, mtI64, B.Imm(0, mtI64), Inner), mtI64);
  end
  else if AExpr is TFuncCallExpr then
  begin
    Result := LowerFuncCall(TFuncCallExpr(AExpr));
    Owned := (TFuncCallExpr(AExpr).ResolvedDecl <> nil) and
      IsManaged(TMethodDecl(TFuncCallExpr(AExpr).ResolvedDecl).ResolvedReturnType);
  end
  else
    Unsupported('expression ' + AExpr.ClassName);
  FOwned := Owned;
end;

function TLowering.LowerInt(AExpr: TASTExpr; const AWhat: string): TMirOperand;
begin
  Result := LowerExpr(AExpr);
  if (Result.Typ <> mtI64) or (KindOf(AExpr.ResolvedType) <> vkInt) then
    Unsupported(AWhat + ' of a non-integer');
end;

function TLowering.LowerCondition(AExpr: TASTExpr): TMirOperand;
begin
  Result := LowerExpr(AExpr);
  if Result.Typ <> mtI8 then
    Unsupported('condition that is not Boolean');
end;

procedure TLowering.LowerAssignment(AStmt: TAssignment);
var
  V: TLocal;
  Value: TMirOperand;
begin
  V := FindVar(AStmt.Name);
  if (V = nil) or AStmt.IsGlobal or AStmt.IsThreadVar or
     (AStmt.ImplicitSelfField <> nil) or (AStmt.SetterCall <> nil) or
     (AStmt.QualifierUnit <> '') then
    Unsupported('assignment to ' + AStmt.Name + ', which is not a local');
  if AStmt.IsWeakLhs or AStmt.IsUnretainedLhs then
    Unsupported('assignment to a weak or unretained variable');
  Value := LowerExpr(AStmt.Expr);
  WriteVar(V, Value, FOwned, 'assignment');
end;

{ Inc(V), Dec(V), with an optional step: the step is evaluated first. }
procedure TLowering.LowerIncDec(ACall: TProcCall; AIsInc: Boolean);
var
  V: TLocal;
  Step, Old: TMirOperand;
  Op: TMirOp;
begin
  if (ACall.Args.Count < 1) or (ACall.Args.Count > 2) or
     (not (TASTExpr(ACall.Args.Items[0]) is TIdentExpr)) or ACall.IsPointerStepScaled then
    Unsupported('Inc or Dec of something that is not a variable');
  V := FindVar(TIdentExpr(ACall.Args.Items[0]).Name);
  if (V = nil) or TIdentExpr(ACall.Args.Items[0]).IsGlobal or
     TIdentExpr(ACall.Args.Items[0]).IsImplicitSelf or (KindOf(V.Desc) <> vkInt) then
    Unsupported('Inc or Dec of something that is not an integer local');
  if ACall.Args.Count = 2 then
    Step := LowerInt(TASTExpr(ACall.Args.Items[1]), 'step')
  else
    Step := B.Imm(1, mtI64);
  Old := ReadVar(V);
  if AIsInc then Op := moAdd else Op := moSub;
  WriteVar(V, B.R(B.Binary(Op, mtI64, Old, Step), mtI64), False, 'Inc or Dec');
end;

{ for V := A to B.  Both bounds are evaluated once and the end is kept at
  the counter's type.  One guard skips an empty range; after the body the
  counter is compared with the end before it is stepped, so it cannot wrap
  past the end of its type, and leaving that way still steps it once. }
procedure TLowering.LowerFor(AStmt: TForStmt);
var
  V: TLocal;
  Limit, C: Int;
  Body, Next, Advance, Last, Done: string;
  Op: TMirOp;
  Cond: TMirCond;
begin
  V := FindVar(AStmt.VarName);
  if AStmt.IsGlobal or (V = nil) or V.ByRef or (KindOf(V.Desc) <> vkInt) then
    Unsupported('for loop over ' + AStmt.VarName);
  WriteVar(V, LowerInt(AStmt.StartExpr, 'for loop bound'), False, 'for loop');
  Limit := B.Copy(mtI64, Narrow(LowerInt(AStmt.EndExpr, 'for loop bound'), V.Desc));
  Body := NewLabel('body');
  Next := NewLabel('next');
  Advance := NewLabel('step');
  Last := NewLabel('last');
  Done := NewLabel('done');
  if AStmt.IsDownTo then
  begin
    Op := moSub;
    if IsUnsignedType(V.Desc) then Cond := mcUGe else Cond := mcSGe;
  end
  else
  begin
    Op := moAdd;
    if IsUnsignedType(V.Desc) then Cond := mcULe else Cond := mcSLe;
  end;
  C := B.Compare(moICmp, Cond, ReadVar(V), B.R(Limit, mtI64));
  Branch(B.R(C, mtI8), Body, Done);
  StartBlock(Body);
  FBreakTo.Add(Done);
  FContinueTo.Add(Next);
  LowerStmt(AStmt.Body);
  FBreakTo.Delete(FBreakTo.Count - 1);
  FContinueTo.Delete(FContinueTo.Count - 1);
  Jump(Next);
  StartBlock(Next);
  C := B.Compare(moICmp, mcEq, ReadVar(V), B.R(Limit, mtI64));
  Branch(B.R(C, mtI8), Last, Advance);
  StartBlock(Advance);
  WriteVar(V, B.R(B.Binary(Op, mtI64, ReadVar(V), B.Imm(1, mtI64)), mtI64), False, 'for loop');
  Jump(Body);
  StartBlock(Last);
  WriteVar(V, B.R(B.Binary(Op, mtI64, ReadVar(V), B.Imm(1, mtI64)), mtI64), False, 'for loop');
  Jump(Done);
  StartBlock(Done);
end;

{ case over an ordinal: the branches are tried in order, each label compared
  with the low 32 bits of the selector, a range as a signed interval. }
procedure TLowering.LowerCaseStmt(AStmt: TCaseStmt);
var
  Sel, Lo, Hi: TMirOperand;
  Labels: TStringList;
  Branch1: TCaseBranch;
  Value: TASTExpr;
  I, J, C, Sel32: Int;
  ElseL, Done, Next, Mid: string;
begin
  if AStmt.IsStringCase then
    Unsupported('case over a string');
  Sel := LowerInt(AStmt.Selector, 'case selector');
  if Sel.IsReg then
    Sel32 := B.Convert(moTrunc, mtI32, Sel)
  else
    Sel32 := B.Copy(mtI32, Low32(Sel));
  ElseL := NewLabel('caseelse');
  Done := NewLabel('caseend');
  Labels := TStringList.Create();
  try
    for I := 0 to AStmt.Branches.Count - 1 do
      Labels.Add(NewLabel('case'));
    for I := 0 to AStmt.Branches.Count - 1 do
    begin
      Branch1 := TCaseBranch(AStmt.Branches.Items[I]);
      for J := 0 to Branch1.Values.Count - 1 do
      begin
        Value := TASTExpr(Branch1.Values.Items[J]);
        Next := NewLabel('casenext');
        if Value is TSetRangeExpr then
        begin
          Lo := Low32(LowerInt(TSetRangeExpr(Value).LowExpr, 'case label'));
          C := B.Compare(moICmp, mcSLt, B.R(Sel32, mtI32), Lo);
          Mid := NewLabel('caselow');
          Branch(B.R(C, mtI8), Next, Mid);
          StartBlock(Mid);
          Hi := Low32(LowerInt(TSetRangeExpr(Value).HighExpr, 'case label'));
          C := B.Compare(moICmp, mcSGt, B.R(Sel32, mtI32), Hi);
          Branch(B.R(C, mtI8), Next, Labels.Strings[I]);
        end
        else
        begin
          Lo := Low32(LowerInt(Value, 'case label'));
          C := B.Compare(moICmp, mcEq, B.R(Sel32, mtI32), Lo);
          Branch(B.R(C, mtI8), Labels.Strings[I], Next);
        end;
        StartBlock(Next);
      end;
    end;
    Jump(ElseL);
    for I := 0 to AStmt.Branches.Count - 1 do
    begin
      StartBlock(Labels.Strings[I]);
      LowerStmt(TCaseBranch(AStmt.Branches.Items[I]).Stmt);
      Jump(Done);
    end;
    StartBlock(ElseL);
    LowerStmt(AStmt.ElseStmt);
    Jump(Done);
    StartBlock(Done);
  finally
    Labels.Free();
  end;
end;

procedure TLowering.LowerStmts(AStmts: TObjectList);
var
  I: Int;
begin
  for I := 0 to AStmts.Count - 1 do
    LowerStmt(TASTStmt(AStmts.Items[I]));
end;

procedure TLowering.LowerStmt(AStmt: TASTStmt);
var
  ThenL, ElseL, Join, Head, Body, Done: string;
  Cond: TMirOperand;
  Call: TProcCall;
begin
  if AStmt = nil then
    Exit;
  if not FOpen then
    StartBlock(NewLabel('dead'));
  if AStmt is TCompoundStmt then
    LowerStmts(TCompoundStmt(AStmt).Stmts)
  else if AStmt is TAssignment then
    LowerAssignment(TAssignment(AStmt))
  else if AStmt is TIfStmt then
  begin
    Cond := LowerCondition(TIfStmt(AStmt).Condition);
    ThenL := NewLabel('then');
    Join := NewLabel('endif');
    ElseL := Join;
    if TIfStmt(AStmt).ElseStmt <> nil then
      ElseL := NewLabel('else');
    Branch(Cond, ThenL, ElseL);
    StartBlock(ThenL);
    LowerStmt(TIfStmt(AStmt).ThenStmt);
    Jump(Join);
    if TIfStmt(AStmt).ElseStmt <> nil then
    begin
      StartBlock(ElseL);
      LowerStmt(TIfStmt(AStmt).ElseStmt);
      Jump(Join);
    end;
    StartBlock(Join);
  end
  else if AStmt is TWhileStmt then
  begin
    Head := NewLabel('while');
    Body := NewLabel('body');
    Done := NewLabel('done');
    Jump(Head);
    StartBlock(Head);
    Cond := LowerCondition(TWhileStmt(AStmt).Condition);
    Branch(Cond, Body, Done);
    StartBlock(Body);
    FBreakTo.Add(Done);
    FContinueTo.Add(Head);
    LowerStmt(TWhileStmt(AStmt).Body);
    FBreakTo.Delete(FBreakTo.Count - 1);
    FContinueTo.Delete(FContinueTo.Count - 1);
    Jump(Head);
    StartBlock(Done);
  end
  else if AStmt is TRepeatStmt then
  begin
    Body := NewLabel('repeat');
    Head := NewLabel('until');
    Done := NewLabel('done');
    Jump(Body);
    StartBlock(Body);
    FBreakTo.Add(Done);
    FContinueTo.Add(Head);
    LowerStmt(TRepeatStmt(AStmt).Body);
    FBreakTo.Delete(FBreakTo.Count - 1);
    FContinueTo.Delete(FContinueTo.Count - 1);
    Jump(Head);
    StartBlock(Head);
    Cond := LowerCondition(TRepeatStmt(AStmt).Condition);
    Branch(Cond, Done, Body);
    StartBlock(Done);
  end
  else if AStmt is TForStmt then
    LowerFor(TForStmt(AStmt))
  else if AStmt is TCaseStmt then
    LowerCaseStmt(TCaseStmt(AStmt))
  else if AStmt is TExitStmt then
  begin
    if TExitStmt(AStmt).ResultAssign <> nil then
      LowerStmt(TExitStmt(AStmt).ResultAssign)
    else if TExitStmt(AStmt).Value <> nil then
      Unsupported('Exit with a value the analyser did not lower');
    Jump('exit');
  end
  else if AStmt is TBreakStmt then
  begin
    if FBreakTo.Count = 0 then
      Unsupported('Break outside a loop');
    Jump(FBreakTo.Strings[FBreakTo.Count - 1]);
  end
  else if AStmt is TContinueStmt then
  begin
    if FContinueTo.Count = 0 then
      Unsupported('Continue outside a loop');
    Jump(FContinueTo.Strings[FContinueTo.Count - 1]);
  end
  else if AStmt is TProcCall then
  begin
    Call := TProcCall(AStmt);
    if (Call.LoweredCall <> nil) or Call.IsIndirectCall or Call.IsImplicitSelfMethod or
       Call.IsProcFieldCall then
      Unsupported('indirect or method call ' + Call.Name);
    if (Call.ResolvedDecl = nil) and (not Call.ResolvesToUserRoutine) and
       SameText(Call.Name, 'Inc') then
      LowerIncDec(Call, True)
    else if (Call.ResolvedDecl = nil) and (not Call.ResolvesToUserRoutine) and
            SameText(Call.Name, 'Dec') then
      LowerIncDec(Call, False)
    else
    begin
      { a function called as a statement: the reference it returns is dropped }
      Cond := LowerCall(TMethodDecl(Call.ResolvedDecl), Call.Args, Call.Name);
      if (Cond <> nil) and IsManaged(TMethodDecl(Call.ResolvedDecl).ResolvedReturnType) then
        B.Release(ArcKindOf(TMethodDecl(Call.ResolvedDecl).ResolvedReturnType), Cond);
    end;
  end
  else
    Unsupported('statement ' + AStmt.ClassName);
end;

function TLowering.Run: TMirFunction;
var
  I, J, Params: Int;
  P: TMethodParam;
  D: TVarDecl;
  Ret, T: TMirType;
  Body: TBlock;
  V: TLocal;
begin
  CheckSignature(FDecl, False);
  Body := FDecl.Body;
  if (Body = nil) or FDecl.NoStackFrame or FDecl.IsUnitSection then
    Unsupported('routine without an ordinary body');
  if (FDecl.EnvCaptured <> nil) and (FDecl.EnvCaptured.Count > 0) then
    Unsupported('routine whose locals a closure captures');
  if Body.ProcDecls.Count > 0 then
    Unsupported('routine with nested routines');
  if Body.TypeDecls.Count > 0 then
    Unsupported('routine with local types');

  Ret := mtVoid;
  if FDecl.ResolvedReturnType <> nil then
    Ret := OwnedType(FDecl.ResolvedReturnType, 'result');
  FFunc := TMirFunction.Create(MirRoutineSymbol(FDecl), Ret);
  try
    B := TMirBuilder.Create(FFunc);
    for I := 0 to FDecl.Params.Count - 1 do
    begin
      P := TMethodParam(FDecl.Params.Items[I]);
      if P.IsVarParam or P.IsOutParam then
        AddVar(P.ParamName, B.AddParam(mtPtr), P.ResolvedType, True)
      else
        AddVar(P.ParamName, B.AddParam(ValueType(P.ResolvedType, 'parameter')),
          P.ResolvedType, False);
    end;
    Params := FVars.Count;
    if Ret <> mtVoid then
      AddVar('Result', -1, FDecl.ResolvedReturnType, False);
    for I := 0 to Body.Decls.Count - 1 do
    begin
      D := TVarDecl(Body.Decls.Items[I]);
      if D.IsGlobal or D.IsThreadVar or D.IsBlockScoped or (D.InitConst <> nil) or
         D.IsWeak or D.IsUnretained then
        Unsupported('local declaration that is not a plain variable');
      OwnedType(D.ResolvedType, 'local');
      for J := 0 to D.Names.Count - 1 do
        AddVar(D.Names.Strings[J], -1, D.ResolvedType, False);
    end;
    { the managed slots, in the order the runtime releases them when an
      exception unwinds the frame: locals, parameters, Result }
    for I := Params to FVars.Count - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if IsManaged(V.Desc) and (FVarNames.Strings[I] <> 'result') then
      begin
        V.Slot := 'l.' + FVarNames.Strings[I];
        B.AddManagedSlot(V.Slot, ArcKindOf(V.Desc));
      end;
    end;
    for I := 0 to Params - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if IsManaged(V.Desc) and (not V.ByRef) and
         (not TMethodParam(FDecl.Params.Items[I]).IsConstParam) then
      begin
        V.Slot := 'p.' + FVarNames.Strings[I];
        B.AddManagedSlot(V.Slot, ArcKindOf(V.Desc));
      end;
    end;
    if (Ret <> mtVoid) and IsManaged(FDecl.ResolvedReturnType) then
    begin
      FindVar('Result').Slot := 'result';
      B.AddManagedSlot('result', ArcKindOf(FDecl.ResolvedReturnType));
    end;

    StartBlock('entry');
    for I := 0 to Params - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if V.Slot <> '' then
      begin
        { a by-value reference is the routine's own from here on }
        B.Retain(ArcKindOf(V.Desc), B.R(V.Reg, mtPtr));
        B.Store(mtPtr, B.R(V.Reg, mtPtr), B.R(B.SlotAddr(V.Slot), mtPtr));
      end
      else if (not V.ByRef) and (KindOf(V.Desc) = vkInt) and (ByteSizeOf(V.Desc) < 8) then
        { an integer argument arrives with only its type's bits defined }
        B.CopyTo(V.Reg, mtI64, Narrow(B.R(V.Reg, mtI64), V.Desc));
    end;
    for I := Params to FVars.Count - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if V.Slot = '' then
      begin
        T := ValueType(V.Desc, 'local');
        V.Reg := B.Copy(T, B.Imm(0, T));
      end;
    end;
    LowerStmts(Body.Stmts);
    Jump('exit');
    StartBlock('exit');
    for I := Params to FVars.Count - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if (V.Slot <> '') and (V.Slot <> 'result') then
        B.Release(ArcKindOf(V.Desc), SlotValue(V.Slot));
    end;
    for I := 0 to Params - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if V.Slot <> '' then
        B.Release(ArcKindOf(V.Desc), SlotValue(V.Slot));
    end;
    if Ret = mtVoid then
      B.RetVoid()
    else
      B.Ret(Ret, ReadVar(FindVar('Result')));
    Result := FFunc;
  except
    FFunc.Free();
    raise;
  end;
end;

function LowerRoutine(ADecl: TMethodDecl): TMirFunction;
var
  L: TLowering;
begin
  L := TLowering.Create(ADecl);
  try
    Result := L.Run();
  finally
    L.Free();
  end;
end;

end.
