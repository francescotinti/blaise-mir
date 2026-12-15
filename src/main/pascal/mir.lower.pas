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

    * standalone routines and the methods of classes, constructors and
      destructors included (not nested, generic, static or record methods),
      with any number of parameters;
    * values of the integer types of every width, enumerations, Boolean,
      unmanaged pointers, class references and strings, as parameters (by
      value, const, var or out), locals and results;
    * assignment, if, while, repeat, for, case, Exit, Break, Continue,
      begin..end, Inc and Dec;
    * try/finally and try/except with their on clauses, raise; inside a
      handler (not a jump that leaves a finally block);
    * integer arithmetic including div, mod and the shifts, comparisons,
      short-circuit Boolean operators, Ord and casts between integer types;
    * fields of class instances, read and written, also through an implicit
      Self;
    * string literals, Length and equality of strings, concatenation and
      the runtime's string routines, Format over integers, Booleans and
      strings, S[I], casts between class references and pointers, is;
    * X in [a set literal];
    * records with nothing reference-counted in them, as locals, parameters
      (by value, const, var, out) and fields, with their fields read and
      written and whole records copied (not as results); a record holding
      strings or objects where it is only an address: a field of an object
      or a var parameter, its fields read and written;
    * Free on a local, a var parameter or a field of any object; SizeOf;
      the runtime's path and file routines over one string;
    * arrays that are fields, dynamic or static: elements read and written
      with upstream's range checks, Length, High and Low, SetLength;
    * pointers: arithmetic in bytes (the semantic pass scales a typed
      pointer's step), P^ read and written for a plain pointed type, casts
      between pointer types, Inc and Dec, OrdAt;
    * Write and WriteLn of strings, Booleans and integers; static methods
      and static variables of a class; ClassName;
    * module-level variables whose label is certain: read, written, stepped
      with Inc and Dec, passed by reference, and their fields;
    * constructor calls, Free on a local or a field of Self, raise;
    * arguments passed by reference from locals and parameters;
    * direct calls passing arguments by value; method calls, dispatched
      through the vtable when the method is virtual; inherited calls; reads
      of properties backed by a getter.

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
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen, blaise.codegen.arcshapes,
  mir.types, mir.instr, mir.build;

type
  EMirUnsupported = class(Exception);
  { internal: a variable turned out to have its address taken, and the
    routine is lowered again with that variable in the frame }
  EMirAddressTaken = class(Exception);

type
  { What the lowering asks of the program the routine is part of.  The
    string literals and the type information stay upstream's: a routine
    refers to them by the labels upstream gave them. }
  TMirEnv = class
  public
    { Asks for a line marker before each statement, for debug information. }
    WantLines: Boolean;
    { The label of the pooled literal AValue, '' when there is none. }
    function StringLabel(const AValue: string): string; virtual;
    function HasSymbol(const AName: string): Boolean; virtual;
    { The label of the module-level variable AName, '' unless exactly one
      label can be it. }
    function GlobalLabel(const AName: string): string; virtual;
  end;

{ The caller owns the result.  Raises EMirUnsupported.  Without AEnv a
  routine that needs a literal or a type's symbol is refused. }
function LowerRoutine(ADecl: TMethodDecl; AEnv: TMirEnv = nil): TMirFunction;

{ The assembly symbol of a routine, as the upstream backend names it. }
function MirRoutineSymbol(ADecl: TMethodDecl): string;

implementation

type
  TValKind = (vkNone, vkInt, vkBool, vkPtr);

  { A try statement being lowered: the finally block a jump out of it has to
    run, nil for a try/except. }
  TTryCtx = class
  public
    FinallyBody: TCompoundStmt;   { not owned }
  end;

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
    FAppendReach: TStringList;    { locals something besides their slot can
                                    reach, by upstream's rule }
    FRecvRecord: Boolean;         { LowerReceiver gave the address of a global
                                    record }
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
    FCallOwned: Boolean;          { the same, for what LowerCall returned }
    FFresh: Boolean;              { the value LowerExpr just returned is a
                                    string the runtime made, on which this
                                    routine took the first reference }
    FCallFresh: Boolean;          { the same, for what LowerFuncCall returned }
    FTemps: Int;
    FHeld: TStringList;           { slots of the temporaries held for the
                                    calls being lowered, innermost last }
    FHeldKinds: array of TMirArcKind;
    FStmtHeld: TStringList;       { slots of the temporaries that live until
                                    the statement, or its condition, is done }
    FStmtKinds: array of TMirArcKind;
    FSelfReg: Int;                { -1 outside a method }
    FTries: TObjectList;          { the try statements open here, outermost
                                    first; not owning }
    FTryPool: TObjectList;        { owns every TTryCtx }
    FLoopTry: array of Int;       { per open loop, FTries.Count when entered }
    FInFinally: Int;              { depth of finally blocks being lowered }
    FFinallyLoops: Int;           { FBreakTo.Count when the innermost began }
    FHandlerVars: TStringList;    { the variable of each handler being
                                    lowered, '' for none }
    FTempKinds: array of TMirArcKind;
    { Slots are reused once what held them is done, so a frame grows with
      what is live at one time and not with the routine's length. }
    FFreeStr, FFreeCls: TStringList;  { temporaries nothing holds, by kind }
    FTmpLog: TStringList;             { every temporary taken, in order }
    FTmpLogKinds: array of TMirArcKind;
    FFreeFmt: TStringList;            { Format blocks not in use: 'N|slot' }
    FFreeExc: TStringList;            { exception frames of finished tries }
    FLastExcSlot: string;             { the one BeginTry took }
    FExcSlots: Int;
    FFormats: Int;
    FEnv: TMirEnv;                { not owned; may be nil }
    FAddrTaken: TStringList;      { not owned: the variables, in lower case,
                                    whose address a call takes }
    FNoArgs: TObjectList;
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
    function LoadAt(AAddr: TMirOperand; AType: TTypeDesc; const AWhat: string): TMirOperand;
    procedure StoreAt(AAddr: TMirOperand; AType: TTypeDesc; AValue: TMirOperand;
      AOwned, AUnretained: Boolean; const AWhat: string);
    function ReadVar(AVar: TLocal): TMirOperand;
    procedure WriteVar(AVar: TLocal; AValue: TMirOperand; AOwned: Boolean;
      const AWhat: string);
    function NewTemp(AValue: TMirOperand; AType: TTypeDesc): string;
    procedure ReleaseTemp(const ASlot: string; AKind: TMirArcKind);
    procedure GiveBack(const ASlot: string; AKind: TMirArcKind);
    procedure HoldTemp(AValue: TMirOperand; AType: TTypeDesc);
    procedure DropTemps(AMark: Int);
    procedure HoldForStatement(AValue: TMirOperand; AType: TTypeDesc);
    procedure EndFullExpression;
    function SelfValue: TMirOperand;
    function FieldAddr(ABase: TMirOperand; AField: TFieldInfo): TMirOperand;
    function LowerReceiver(const AName: string; AExpr: TASTExpr; AImplicitBase: TFieldInfo;
      out AType: TTypeDesc; AGlobal: Int = 0): TMirOperand;
    function LowerMemberCall(const AName: string; AExpr: TASTExpr; AImplicitBase: TFieldInfo;
      ADecl: TMethodDecl; AArgs: TObjectList; const AMember: string): TMirOperand;
    function LowerFieldAccess(AExpr: TFieldAccessExpr): TMirOperand;
    procedure LowerFieldAssignment(AStmt: TFieldAssignment);
    procedure DiscardResult(AValue: TMirOperand; ADecl: TMethodDecl);
    function AddressArgument(AExpr: TASTExpr; AParam: TMethodParam; const AName: string): TMirOperand;
    function LowerCall(ADecl: TMethodDecl; AArgs: TObjectList; const AName: string;
      ASelf: TMirOperand = nil; AVirtual: Boolean = False): TMirOperand;
    function ClassStem(AType: TTypeDesc): string;
    function TypeInfoOf(AType: TTypeDesc): TMirOperand;
    function LowerConstruct(AType: TTypeDesc; ADecl: TMethodDecl; AArgs: TObjectList;
      const AName: string): TMirOperand;
    procedure NoteLoop;
    procedure PopExcFrame;
    procedure LeaveTries(ADepth: Int);
    procedure LowerFinally(ABody: TCompoundStmt);
    procedure ReleaseTempsSince(AFirst, ALast: Int);
    function BeginTry(AFinally: TCompoundStmt; out AHandler: string): Int;
    procedure LowerTryFinally(AStmt: TTryFinallyStmt);
    procedure LowerTryExcept(AStmt: TTryExceptStmt);
    procedure LowerFree(AStmt: TMethodCallStmt);
    procedure LowerRaise(AStmt: TRaiseStmt);
    function LowerCompare(AExpr: TBinaryExpr): TMirOperand;
    function LowerShortCircuit(AExpr: TBinaryExpr): TMirOperand;
    function LowerDivision(AExpr: TBinaryExpr; L, R: TMirOperand): TMirOperand;
    function LowerBinary(AExpr: TBinaryExpr): TMirOperand;
    function LowerFuncCall(ACall: TFuncCallExpr): TMirOperand;
    function LowerBuiltin(ACall: TFuncCallExpr; out AFresh: Boolean): TMirOperand;
    function LowerFormat(ACall: TFuncCallExpr): TMirOperand;
    function PlaceHolds(AType: TTypeDesc; AIsClassAccess: Boolean): Boolean;
    function GlobalAddr(const AName: string): TMirOperand;
    function ArrayStorage(AExpr: TASTExpr; out AArr: TTypeDesc): TMirOperand;
    function ElemAddr(AStorage: TMirOperand; AArr: TTypeDesc; AIdx: TMirOperand): TMirOperand;
    procedure StoreElement(AField: TFieldAssignment; ASub: TStaticSubscriptAssign);
    procedure LowerSetLength(ACall: TProcCall);
    procedure LowerWrite(ACall: TProcCall; ANewline: Boolean);
    function IsFieldPlace(AExpr: TASTExpr): Boolean;
    function IsGlobalPlace(AExpr: TASTExpr): Boolean;
    function FieldPlace(AExpr: TASTExpr; const AWhat: string; out AField: TFieldInfo; AIndexed: Boolean = False): TMirOperand;
    function LowerSubscript(AExpr: TStringSubscriptExpr): TMirOperand;
    function LowerIn(AExpr: TBinaryExpr): TMirOperand;
    function StringOperand(AExpr: TASTExpr): TMirOperand;
    function FreshString(AReg: Int): TMirOperand;
    function LowerConcat(AExpr: TBinaryExpr): TMirOperand;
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
    tyPointer, tyPChar, tyNil, tyClass, tyString:
      Result := vkPtr;
  end;
end;

{ A record with nothing in it the runtime counts references to: copying it
  is copying its bytes. }
function IsPlainRecord(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and (AType.Kind = tyRecord) and
    not ArcTypeHasManagedContent(AType);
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
  FAppendReach := TStringList.Create();
  FAppendReach.CaseSensitive := False;
  CollectReachableLocals(ADecl, FAppendReach);
  FVarNames := TStringList.Create();
  FVars := TObjectList.Create(True);
  FBreakTo := TStringList.Create();
  FContinueTo := TStringList.Create();
  FHeld := TStringList.Create();
  FStmtHeld := TStringList.Create();
  FTries := TObjectList.Create(False);
  FTryPool := TObjectList.Create(True);
  FHandlerVars := TStringList.Create();
  FNoArgs := TObjectList.Create(False);
  FFreeStr := TStringList.Create();
  FFreeCls := TStringList.Create();
  FTmpLog := TStringList.Create();
  FFreeFmt := TStringList.Create();
  FFreeExc := TStringList.Create();
  FSelfReg := -1;
  FLabels := 0;
  FOpen := False;
end;

destructor TLowering.Destroy;
begin
  FNoArgs.Free();
  FFreeStr.Free();
  FFreeCls.Free();
  FTmpLog.Free();
  FFreeFmt.Free();
  FFreeExc.Free();
  FAppendReach.Free();
  FHandlerVars.Free();
  FTryPool.Free();
  FTries.Free();
  FStmtHeld.Free();
  FHeld.Free();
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
  { a record is handled through its address }
  if (AType <> nil) and (AType.Kind = tyRecord) then
    Exit(mtPtr);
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
  if (ADecl.OwnerTypeName <> '') and
     (ADecl.IsRecordMethod or ADecl.IsOperator) then
    Unsupported('record or static method ' + ADecl.OwnerTypeName + '.' + ADecl.Name);
  if (ADecl.TypeParams <> nil) or (ADecl.OwnerTypeParams <> nil) then
    Unsupported('generic routine ' + ADecl.Name);
  if ADecl.IsVarArgs or ADecl.IsExternal then
    Unsupported('external routine ' + ADecl.Name);
  if (ADecl.EnclosingDecl <> nil) or ADecl.IsAnonThunk or
     ((ADecl.CapturedVars <> nil) and (ADecl.CapturedVars.Count > 0)) then
    Unsupported('nested routine or closure ' + ADecl.Name);
  for I := 0 to ADecl.Params.Count - 1 do
  begin
    P := TMethodParam(ADecl.Params.Items[I]);
    if P.IsOpenArray then
      Unsupported('open-array parameter ' + P.ParamName);
    if P.IsVarParam or P.IsOutParam then
      OwnedType(P.ResolvedType, 'var parameter ' + P.ParamName)
    else if P.IsConstParam or AIsCallee then
      { a const parameter is borrowed; a by-value one is the callee's to
        retain, so the caller of either passes the bare value }
      ValueType(P.ResolvedType, 'parameter ' + P.ParamName)
    else
      OwnedType(P.ResolvedType, 'parameter ' + P.ParamName);
  end;
  if ADecl.ResolvedReturnType <> nil then
  begin
    if ADecl.ResolvedReturnType.Kind = tyRecord then
      Unsupported('result of record type ' + ADecl.ResolvedReturnType.Name);
    OwnedType(ADecl.ResolvedReturnType, 'result');
  end;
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

{ The value of type AType stored at AAddr, extended as a variable of that
  type is. }
function TLowering.LoadAt(AAddr: TMirOperand; AType: TTypeDesc; const AWhat: string): TMirOperand;
var
  Stored: TMirType;
  V: Int;
begin
  ValueType(AType, AWhat);
  if AType.Kind = tyRecord then
    Exit(AAddr);      { the record's value is where it is }
  Stored := StorageType(AType);
  V := B.Load(Stored, AAddr);
  if (KindOf(AType) <> vkInt) or (Stored = mtI64) then
    Result := B.R(V, Stored)
  else if IsUnsignedType(AType) then
    Result := B.R(B.Convert(moZExt, mtI64, B.R(V, Stored)), mtI64)
  else
    Result := B.R(B.Convert(moSExt, mtI64, B.R(V, Stored)), mtI64);
end;

{ Stores AValue at AAddr, where a variable or field of type AType lives. }
procedure TLowering.StoreAt(AAddr: TMirOperand; AType: TTypeDesc; AValue: TMirOperand;
  AOwned, AUnretained: Boolean; const AWhat: string);
var
  Want, Stored: TMirType;
begin
  Want := ValueType(AType, AWhat);
  if AValue.Typ <> Want then
    Unsupported(AWhat + ' with a conversion from ' + MirTypeName(AValue.Typ) +
      ' to ' + MirTypeName(Want));
  if (AType.Kind = tyRecord) and not IsPlainRecord(AType) then
    { its strings and objects would have to be retained one by one }
    Unsupported(AWhat + ' of a whole record with managed fields');
  if IsPlainRecord(AType) then
  begin
    { AValue is the address of the record to copy }
    B.Call('memcpy', mtVoid, [AAddr, AValue, B.Imm(AType.RawSize(), mtI64)]);
    Exit;
  end;
  if IsManaged(AType) and (not AUnretained) then
  begin
    StoreManaged(AAddr, ArcKindOf(AType), AValue, AOwned);
    Exit;
  end;
  if AOwned then
  begin
    { a call's result stored where no reference is kept: upstream stores it
      and gives back the reference the call handed over }
    if (AType.Kind <> tyClass) or (not AUnretained) or (Want <> mtPtr) then
      Unsupported(AWhat + ' of a call''s result to an unretained reference');
    B.Store(mtPtr, AValue, AAddr);
    B.Release(akClass, Dup(AValue));
    Exit;
  end;
  Stored := StorageType(AType);
  if Stored = Want then
    B.Store(Stored, AValue, AAddr)
  else if AValue.IsReg then
    B.Store(Stored, B.R(B.Convert(moTrunc, Stored, AValue), Stored), AAddr)
  else
    B.Store(Stored, B.Imm(WrapConst(AValue.Value, ByteSizeOf(AType), False), Stored), AAddr);
end;

function TLowering.ReadVar(AVar: TLocal): TMirOperand;
begin
  if AVar.Slot <> '' then
    Result := SlotValue(AVar.Slot)
  else if AVar.ByRef then
    Result := LoadAt(B.R(AVar.Reg, mtPtr), AVar.Desc, 'variable')
  else
    Result := B.R(AVar.Reg, ValueType(AVar.Desc, 'variable'));
end;

procedure TLowering.WriteVar(AVar: TLocal; AValue: TMirOperand; AOwned: Boolean;
  const AWhat: string);
var
  Want: TMirType;
begin
  if (AVar.Slot <> '') or AVar.ByRef then
  begin
    StoreAt(AddrOf(AVar), AVar.Desc, AValue, AOwned, False, AWhat);
    Exit;
  end;
  Want := ValueType(AVar.Desc, AWhat);
  if AValue.Typ <> Want then
    Unsupported(AWhat + ' with a conversion from ' + MirTypeName(AValue.Typ) +
      ' to ' + MirTypeName(Want));
  if IsManaged(AVar.Desc) then
    Unsupported(AWhat + ' to a const parameter');
  B.CopyTo(AVar.Reg, Want, Narrow(AValue, AVar.Desc));
end;

{ A managed slot of its own for a reference this routine owns only for a
  while, so that an exception meanwhile does not leak it.  The slot goes
  ahead of the variables' slots: an unwinding exception releases the
  temporaries first, as upstream does. }
function TLowering.NewTemp(AValue: TMirOperand; AType: TTypeDesc): string;
var
  Free: TStringList;
begin
  if not IsManaged(AType) then
    Unsupported('owned value that is not a class reference or a string');
  { one nothing holds any more, of the same kind (the unwind table records
    the kind of each slot), or a new one.  A free slot holds nil. }
  if ArcKindOf(AType) = akString then
    Free := FFreeStr
  else
    Free := FFreeCls;
  if Free.Count > 0 then
  begin
    Result := Free.Strings[Free.Count - 1];
    Free.Delete(Free.Count - 1);
  end
  else
  begin
    Result := 'tmp' + IntToStr(FTemps + 1);
    B.AddManagedSlot(Result, ArcKindOf(AType), FTemps);
    SetLength(FTempKinds, FTemps + 1);
    FTempKinds[FTemps] := ArcKindOf(AType);
    Inc(FTemps);
  end;
  FTmpLog.Add(Result);
  SetLength(FTmpLogKinds, FTmpLog.Count);
  FTmpLogKinds[FTmpLog.Count - 1] := ArcKindOf(AType);
  B.Store(mtPtr, Dup(AValue), B.R(B.SlotAddr(Result), mtPtr));
end;

{ The slot is emptied before the release, so that a destructor that raises
  does not have the unwinder release the value again.  A slot never filled
  on this path holds nil, whose release does nothing. }
procedure TLowering.ReleaseTemp(const ASlot: string; AKind: TMirArcKind);
var
  T: Int;
  Addr: TMirOperand;
begin
  Addr := B.R(B.SlotAddr(ASlot), mtPtr);
  T := B.Load(mtPtr, Addr);
  B.Store(mtPtr, B.Imm(0, mtPtr), Dup(Addr));
  B.Release(AKind, B.R(T, mtPtr));
end;

{ An owned argument lives until the call it is passed to returns. }
procedure TLowering.HoldTemp(AValue: TMirOperand; AType: TTypeDesc);
begin
  FHeld.Add(NewTemp(AValue, AType));
  SetLength(FHeldKinds, FHeld.Count);
  FHeldKinds[FHeld.Count - 1] := ArcKindOf(AType);
end;

{ The temporary's holder is done with it and has released it: the slot can
  hold the next value of its kind. }
procedure TLowering.GiveBack(const ASlot: string; AKind: TMirArcKind);
begin
  if AKind = akString then
  begin
    if FFreeStr.IndexOf(ASlot) < 0 then
      FFreeStr.Add(ASlot);
  end
  else if FFreeCls.IndexOf(ASlot) < 0 then
    FFreeCls.Add(ASlot);
end;

procedure TLowering.DropTemps(AMark: Int);
var
  I: Int;
begin
  for I := AMark to FHeld.Count - 1 do
  begin
    ReleaseTemp(FHeld.Strings[I], FHeldKinds[I]);
    GiveBack(FHeld.Strings[I], FHeldKinds[I]);
  end;
  while FHeld.Count > AMark do
    FHeld.Delete(FHeld.Count - 1);
end;

{ An owned object used as a receiver - of a method call or of a field
  access - lives until the whole expression it is part of has been
  evaluated and its value stored: the end of a simple statement, or of the
  condition, bounds or selector of a compound one. }
procedure TLowering.HoldForStatement(AValue: TMirOperand; AType: TTypeDesc);
begin
  FStmtHeld.Add(NewTemp(AValue, AType));
  SetLength(FStmtKinds, FStmtHeld.Count);
  FStmtKinds[FStmtHeld.Count - 1] := ArcKindOf(AType);
end;

{ Releases the receivers held, the latest first. }
procedure TLowering.EndFullExpression;
var
  I: Int;
begin
  for I := FStmtHeld.Count - 1 downto 0 do
  begin
    ReleaseTemp(FStmtHeld.Strings[I], FStmtKinds[I]);
    GiveBack(FStmtHeld.Strings[I], FStmtKinds[I]);
  end;
  FStmtHeld.Clear();
end;

function TLowering.SelfValue: TMirOperand;
begin
  if FSelfReg < 0 then
    Unsupported('Self outside a method');
  Result := B.R(FSelfReg, mtPtr);
end;

function TLowering.FieldAddr(ABase: TMirOperand; AField: TFieldInfo): TMirOperand;
begin
  if AField.Offset = 0 then
    Result := ABase
  else
    Result := B.R(B.Binary(moAdd, mtPtr, ABase, B.Imm(AField.Offset, mtPtr)), mtPtr);
end;

{ The object a member is reached through: an expression, a field of Self, or
  a variable by name.  AType is nil for Self, which is a class instance.
  FOwned tells whether the routine owns the reference. }
{ The address of a module-level variable.  Upstream names its label by
  rules of its own (the owning unit, a clash with a routine's name); the
  environment answers only when one label alone can be the variable. }
function TLowering.GlobalAddr(const AName: string): TMirOperand;
var
  Lbl: string;
begin
  Lbl := '';
  if FEnv <> nil then
    Lbl := FEnv.GlobalLabel(AName);
  if Lbl = '' then
    Unsupported('global variable ' + AName + ' whose label is not certain');
  Result := B.R(B.SymAddr(Lbl), mtPtr);
end;

{ What LowerReceiver is to make of a name: 0 a local, 1 a global holding an
  object, 2 a global record. }
function GlobalKind(AIsGlobal, AIsClassAccess: Boolean): Int;
begin
  Result := 0;
  if AIsGlobal then
  begin
    if AIsClassAccess then Result := 1 else Result := 2;
  end;
end;

{ Whether a receiver of type AType (nil for Self) is something a field can
  be offset from: an object when the access is a class access, else a plain
  record. }
function TLowering.PlaceHolds(AType: TTypeDesc; AIsClassAccess: Boolean): Boolean;
begin
  if (AType = nil) or (AType.Kind = tyClass) then
    Result := AIsClassAccess
  else
    Result := (not AIsClassAccess) and (AType.Kind = tyRecord);
end;

function TLowering.LowerReceiver(const AName: string; AExpr: TASTExpr;
  AImplicitBase: TFieldInfo; out AType: TTypeDesc; AGlobal: Int = 0): TMirOperand;
var
  V: TLocal;
begin
  AType := nil;
  FRecvRecord := False;
  if (AExpr = nil) and (AGlobal <> 0) then
  begin
    { a module-level variable: the object it holds, or the record it is.
      Its type is not looked up: the access says which of the two it is. }
    FOwned := False;
    Result := GlobalAddr(AName);
    if AGlobal = 1 then
      Result := B.R(B.Load(mtPtr, Result), mtPtr)
    else
      FRecvRecord := True;
    Exit;
  end;
  if AExpr <> nil then
  begin
    Result := LowerExpr(AExpr);
    AType := AExpr.ResolvedType;
    if AType = nil then
      Unsupported('receiver with no resolved type');
    Exit;
  end;
  FOwned := False;
  if AImplicitBase <> nil then
  begin
    if AImplicitBase.IsWeak then
      Unsupported('weak field ' + AImplicitBase.Name);
    AType := AImplicitBase.TypeDesc;
    Result := LoadAt(FieldAddr(SelfValue(), AImplicitBase), AType, 'field');
  end
  else if SameText(AName, 'Self') and (FSelfReg >= 0) then
    Result := SelfValue()
  else
  begin
    V := FindVar(AName);
    if V = nil then
      Unsupported('receiver ' + AName + ' that is not a local or parameter');
    AType := V.Desc;
    Result := ReadVar(V);
  end;
end;

{ Recv.Method(Args), the receiver given as for LowerReceiver.  Returns nil
  for a procedure. }
function TLowering.LowerMemberCall(const AName: string; AExpr: TASTExpr;
  AImplicitBase: TFieldInfo; ADecl: TMethodDecl; AArgs: TObjectList;
  const AMember: string): TMirOperand;
var
  Recv: TMirOperand;
  RecvType: TTypeDesc;
begin
  if ADecl = nil then
    Unsupported('call to unresolved method ' + AMember);
  Recv := LowerReceiver(AName, AExpr, AImplicitBase, RecvType);
  if (RecvType <> nil) and (RecvType.Kind <> tyClass) then
    Unsupported('method call on a value of type ' + RecvType.Name);
  if FOwned then
    HoldForStatement(Recv, RecvType);
  Result := LowerCall(ADecl, AArgs, AMember, Recv, ADecl.VTableSlot >= 0);
end;

function TLowering.LowerFieldAccess(AExpr: TFieldAccessExpr): TMirOperand;
var
  Index: TObjectList;
  Recv: TMirOperand;
  RecvType: TTypeDesc;
  Base, ArrField: TFieldInfo;
begin
  Result := nil;
  FCallOwned := False;
  if AExpr.IsConstructorCall then
    Exit(LowerConstruct(AExpr.ResolvedType, TMethodDecl(AExpr.ResolvedMethod), FNoArgs,
      AExpr.FieldName));
  if AExpr.IsArrayAccess and (AExpr.PropIndexExpr <> nil) and (AExpr.PropRead = nil) and
     (AExpr.FieldInfo <> nil) and (AExpr.LoweredSubscript = nil) and (not AExpr.IsCharAccess) and
     (not AExpr.IsMethodCall) and (not AExpr.IsConstant) then
  begin
    { Obj.Arr[I]: an element of an array that is a field }
    if ExprMayCall(AExpr.PropIndexExpr) then
      Unsupported('array index that may call');
    Recv := FieldPlace(AExpr, 'array', ArrField, True);
    if (ArrField.TypeDesc = nil) or not (ArrField.TypeDesc.Kind in [tyDynArray, tyStaticArray]) or
       (ElemTypeOf(ArrField.TypeDesc) = nil) then
      Unsupported('subscript of something that is not an array');
    Exit(LoadAt(ElemAddr(Recv, ArrField.TypeDesc,
      LowerInt(AExpr.PropIndexExpr, 'array index')), ElemTypeOf(ArrField.TypeDesc),
      'array element'));
  end;
  if AExpr.IsGlobal and (AExpr.IsMethodCall or (AExpr.PropRead <> nil) or
     (AExpr.FieldInfo = nil) or AExpr.IsImplicitSelf or (AExpr.Base <> nil)) then
    Unsupported('member of a global variable');
  if (AExpr.PropIndexExpr <> nil) and
     ((AExpr.PropRead = nil) or (AExpr.PropReadDecl = nil) or AExpr.IsCharAccess or
      AExpr.IsArrayAccess or (AExpr.LoweredSubscript <> nil)) then
    Unsupported('indexed member that is not a property with a getter');
  if AExpr.IsInterfaceCall then Unsupported('interface call');
  if AExpr.IsClassVarRead and (AExpr.ClassVarEmitName <> '') and (AExpr.ResolvedType <> nil) and
     (FEnv <> nil) and FEnv.HasSymbol(AExpr.ClassVarEmitName) then
    { a static variable is a global under the label the semantic pass gave }
    Exit(LoadAt(B.R(B.SymAddr(AExpr.ClassVarEmitName), mtPtr), AExpr.ResolvedType,
      'static variable'));
  if AExpr.IsClassNameAccess and (AExpr.ResolvedType <> nil) and
     (AExpr.ResolvedType.Kind = tyString) and (not AExpr.IsGlobal) then
  begin
    { Obj.ClassName: the object's vtable, its type information, and the
      name kept 16 bytes in: an immortal string }
    Base := nil;
    if AExpr.IsImplicitSelf then
      Base := AExpr.ImplicitBaseInfo;
    Recv := LowerReceiver(AExpr.RecordName, AExpr.Base, Base, RecvType);
    if (RecvType <> nil) and (RecvType.Kind <> tyClass) then
      Unsupported('ClassName of something that is not an object');
    if FOwned then
      HoldForStatement(Recv, RecvType);
    Recv := B.R(B.Load(mtPtr, Recv), mtPtr);
    Recv := B.R(B.Load(mtPtr, Recv), mtPtr);
    Result := B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, Recv, B.Imm(16, mtPtr)), mtPtr)), mtPtr);
    FCallOwned := False;
    Exit;
  end;
  if AExpr.IsClassNameAccess or AExpr.IsClassTypeAccess or AExpr.IsClassVarRead or
     AExpr.IsStaticPropGet then
    Unsupported('class-level member');
  if (AExpr.LoweredSubscript <> nil) or AExpr.IsBuiltinToString or AExpr.IsCharAccess or
     AExpr.IsArrayAccess or (AExpr.ConstArraySymbol <> '') then
    Unsupported('member access ' + AExpr.FieldName + ' of a kind not covered');
  if AExpr.IsConstant then
  begin
    if KindOf(AExpr.ResolvedType) = vkBool then
      Exit(B.Imm(AExpr.ConstValue, mtI8));
    if KindOf(AExpr.ResolvedType) = vkInt then
      Exit(B.Imm(AExpr.ConstValue, mtI64));
    Unsupported('constant ' + AExpr.FieldName);
  end;
  Base := nil;
  if AExpr.IsImplicitSelf then
    Base := AExpr.ImplicitBaseInfo;
  if AExpr.IsMethodCall then
    Exit(LowerMemberCall(AExpr.RecordName, AExpr.Base, Base,
      TMethodDecl(AExpr.ResolvedMethod), FNoArgs, AExpr.FieldName));
  if (AExpr.PropRead <> nil) and (AExpr.PropIndexExpr <> nil) then
  begin
    { List.Items[I] is the getter called with the index }
    Index := TObjectList.Create(False);
    try
      Index.Add(AExpr.PropIndexExpr);
      Result := LowerMemberCall(AExpr.RecordName, AExpr.Base, Base,
        TMethodDecl(AExpr.PropReadDecl), Index, AExpr.FieldName);
    finally
      Index.Free();
    end;
    Exit;
  end;
  if AExpr.PropRead <> nil then
    Exit(LowerMemberCall(AExpr.RecordName, AExpr.Base, Base,
      TMethodDecl(AExpr.PropReadDecl), FNoArgs, AExpr.FieldName));
  if AExpr.FieldInfo = nil then
    Unsupported('member ' + AExpr.FieldName + ' that is not a field');
  if AExpr.IsCharAccess or AExpr.IsArrayAccess or
     (AExpr.PropIndexExpr <> nil) or (AExpr.LoweredSubscript <> nil) then
    Unsupported('field ' + AExpr.FieldName + ' reached in a way not covered');
  if AExpr.FieldInfo.IsWeak then
    Unsupported('weak field ' + AExpr.FieldName);
  Recv := LowerReceiver(AExpr.RecordName, AExpr.Base, Base, RecvType,
    GlobalKind(AExpr.IsGlobal, AExpr.IsClassAccess));
  { an object and a record are both an address the field is offset from }
  if (not FRecvRecord) and not PlaceHolds(RecvType, AExpr.IsClassAccess) then
    Unsupported('field ' + AExpr.FieldName + ' of a value that is not a class instance or a plain record');
  if FOwned then
    HoldForStatement(Recv, RecvType);
  Result := LoadAt(FieldAddr(Recv, AExpr.FieldInfo), AExpr.FieldInfo.TypeDesc, 'field');
  { the field's value is borrowed, whoever owns the object }
  FCallOwned := False;
end;

{ Obj.Field := Value: the value is evaluated before the object. }
procedure TLowering.LowerFieldAssignment(AStmt: TFieldAssignment);
var
  Value, Recv: TMirOperand;
  Owned: Boolean;
  RecvType: TTypeDesc;
  Base: TFieldInfo;
begin
  if AStmt.SetterCall <> nil then
  begin
    LowerStmt(AStmt.SetterCall);
    Exit;
  end;
  if AStmt.IsClassVarWrite and (AStmt.ClassVarEmitName <> '') and (AStmt.ClassVarLhsType <> nil) and
     (FEnv <> nil) and FEnv.HasSymbol(AStmt.ClassVarEmitName) then
  begin
    Value := LowerExpr(AStmt.Expr);
    Owned := FOwned;
    StoreAt(B.R(B.SymAddr(AStmt.ClassVarEmitName), mtPtr), AStmt.ClassVarLhsType, Value, Owned,
      False, 'assignment to a static variable');
    Exit;
  end;
  if AStmt.IsElemWrite and (AStmt.PropIndexExpr <> nil) and (AStmt.PropWriteInfo = nil) then
  begin
    StoreElement(AStmt, nil);
    Exit;
  end;
  if (AStmt.PropIndexExpr <> nil) or AStmt.IsElemWrite or AStmt.IsClassVarWrite or
     (AStmt.FieldInfo = nil) or
     (AStmt.IsGlobal and (AStmt.IsImplicitSelf or (AStmt.ObjExpr <> nil))) then
    Unsupported('assignment to member ' + AStmt.FieldName + ' of a kind not covered');
  if AStmt.FieldInfo.IsWeak then
    Unsupported('weak field ' + AStmt.FieldName);
  Value := LowerExpr(AStmt.Expr);
  Owned := FOwned;
  Base := nil;
  if AStmt.IsImplicitSelf then
    Base := AStmt.ImplicitBaseInfo;
  Recv := LowerReceiver(AStmt.RecordName, AStmt.ObjExpr, Base, RecvType,
    GlobalKind(AStmt.IsGlobal, AStmt.IsClassAccess));
  if (not FRecvRecord) and not PlaceHolds(RecvType, AStmt.IsClassAccess) then
    Unsupported('assignment to member ' + AStmt.FieldName + ' of a value that is not a class instance or a plain record');
  if FOwned then
    HoldForStatement(Recv, RecvType);
  StoreAt(FieldAddr(Recv, AStmt.FieldInfo), AStmt.FieldInfo.TypeDesc, Value, Owned,
    AStmt.FieldInfo.IsUnretained, 'field assignment');
end;

{ A function called as a statement: the reference it returns is dropped. }
procedure TLowering.DiscardResult(AValue: TMirOperand; ADecl: TMethodDecl);
begin
  if (AValue <> nil) and IsManaged(ADecl.ResolvedReturnType) then
    B.Release(ArcKindOf(ADecl.ResolvedReturnType), AValue);
end;

{ An argument for a var or out parameter: the address of a variable of this
  routine.  A variable held in a register has none: the routine is lowered
  again with that variable in a frame slot. }
function TLowering.AddressArgument(AExpr: TASTExpr; AParam: TMethodParam;
  const AName: string): TMirOperand;
var
  Id: TIdentExpr;
  V: TLocal;
  Field: TFieldInfo;
begin
  if IsFieldPlace(AExpr) then
  begin
    Result := FieldPlace(AExpr, 'argument passed by reference to ' + AName, Field);
    if (Field.TypeDesc = nil) or (AParam.ResolvedType = nil) or
       (Field.TypeDesc.Kind <> AParam.ResolvedType.Kind) then
      Unsupported('argument passed by reference to ' + AName + ' as another type');
    if Field.TypeDesc.Kind = tyRecord then
    begin
      { a record goes by its address whatever the mode }
      if (Field.TypeDesc <> AParam.ResolvedType) or
         (AParam.IsOutParam and not IsPlainRecord(Field.TypeDesc)) then
        Unsupported('argument passed by reference to ' + AName + ' as another type');
    end
    else if (KindOf(Field.TypeDesc) = vkNone) or
            (ByteSizeOf(Field.TypeDesc) <> ByteSizeOf(AParam.ResolvedType)) then
      Unsupported('argument passed by reference to ' + AName + ' as another type');
    Exit;
  end;
  if IsGlobalPlace(AExpr) then
  begin
    if (AParam.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> AParam.ResolvedType.Kind) or
       (KindOf(AExpr.ResolvedType) = vkNone) or
       (ByteSizeOf(AExpr.ResolvedType) <> ByteSizeOf(AParam.ResolvedType)) then
      Unsupported('argument passed by reference to ' + AName + ' as another type');
    Exit(GlobalAddr(TIdentExpr(AExpr).Name));
  end;
  if not (AExpr is TIdentExpr) then
    Unsupported('argument passed by reference to ' + AName + ' that is not a variable');
  Id := TIdentExpr(AExpr);
  V := FindVar(Id.Name);
  if (V = nil) or Id.IsGlobal or Id.IsImplicitSelf or Id.IsImplicitSelfMethod or
     Id.IsConstant or Id.IsMetaclassRef or (Id.QualifierUnit <> '') then
    Unsupported('argument passed by reference to ' + AName + ' that is not a local');
  if (V.Desc = nil) or (AParam.ResolvedType = nil) or
     (V.Desc.Kind <> AParam.ResolvedType.Kind) or
     (ByteSizeOf(V.Desc) <> ByteSizeOf(AParam.ResolvedType)) or
     ((V.Desc.Kind = tyRecord) and ((V.Desc <> AParam.ResolvedType) or
      (AParam.IsOutParam and not IsPlainRecord(V.Desc)))) then
    Unsupported('argument passed by reference to ' + AName + ' as another type');
  if V.ByRef then
    Result := B.R(V.Reg, mtPtr)
  else if V.Slot <> '' then
    Result := B.R(B.SlotAddr(V.Slot), mtPtr)
  else
  begin
    if (FAddrTaken = nil) or (FAddrTaken.IndexOf(LowerCase(Id.Name)) >= 0) then
      Unsupported('argument passed by reference to ' + AName + ' from a const parameter');
    FAddrTaken.Add(LowerCase(Id.Name));
    raise EMirAddressTaken.Create(Id.Name);
  end;
end;

{ Returns nil for a procedure.  ASelf is the receiver of a method call.
  AVirtual dispatches through the receiver's vtable, whose slot k is at
  offset (k + 1) * 8. }
function TLowering.LowerCall(ADecl: TMethodDecl; AArgs: TObjectList; const AName: string;
  ASelf: TMirOperand; AVirtual: Boolean): TMirOperand;
var
  Ops: TObjectList;
  I, Reg, Mark, VT, Fn: Int;
  Op: TMirOperand;
  Want, Ret: TMirType;
begin
  Result := nil;
  if ADecl = nil then
    Unsupported('call to built-in or unresolved routine ' + AName);
  CheckSignature(ADecl, True);
  if ((ADecl.OwnerTypeName <> '') and (not ADecl.IsStatic)) <> (ASelf <> nil) then
    Unsupported('call to ' + AName + ' with or without a receiver, against its declaration');
  if AArgs.Count <> ADecl.Params.Count then
    Unsupported('call to ' + AName + ' relying on default arguments');
  Ops := TObjectList.Create(False);
  Mark := FHeld.Count;
  try
    if ASelf <> nil then
      Ops.Add(ASelf);
    for I := 0 to AArgs.Count - 1 do
    begin
      if TMethodParam(ADecl.Params.Items[I]).IsVarParam or
         TMethodParam(ADecl.Params.Items[I]).IsOutParam then
      begin
        Ops.Add(AddressArgument(TASTExpr(AArgs.Items[I]),
          TMethodParam(ADecl.Params.Items[I]), AName));
        Continue;
      end;
      Op := LowerExpr(TASTExpr(AArgs.Items[I]));
      Want := ValueType(TMethodParam(ADecl.Params.Items[I]).ResolvedType, 'argument');
      if Op.Typ <> Want then
        Unsupported('argument conversion in a call to ' + AName);
      if FOwned then
        HoldTemp(Op, TASTExpr(AArgs.Items[I]).ResolvedType);
      Ops.Add(Op);
    end;
    Ret := mtVoid;
    if ADecl.ResolvedReturnType <> nil then
      Ret := OwnedType(ADecl.ResolvedReturnType, 'result');
    if AVirtual then
    begin
      VT := B.Load(mtPtr, Dup(ASelf));
      Fn := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(VT, mtPtr),
        B.Imm((ADecl.VTableSlot + 1) * 8, mtPtr)), mtPtr));
      Reg := B.CallIndList(B.R(Fn, mtPtr), Ret, Ops);
    end
    else
      Reg := B.CallList(MirRoutineSymbol(ADecl), Ret, Ops);
    DropTemps(Mark);
    if Ret <> mtVoid then
      Result := Narrow(B.R(Reg, Ret), ADecl.ResolvedReturnType);
    FCallOwned := IsManaged(ADecl.ResolvedReturnType);
  finally
    Ops.Free();
  end;
end;

{ The stem of the symbols upstream gives a class (typeinfo_, vtable_,
  _FieldCleanup_): the class's name, behind its unit's when the unit
  declares it.  Found by asking which one upstream emitted. }
function TLowering.ClassStem(AType: TTypeDesc): string;
var
  I: Int;
begin
  if (AType = nil) or (AType.Kind <> tyClass) or (AType.Name = '') or (FEnv = nil) then
    Unsupported('symbols of something that is not a class');
  Result := '';
  { an instance of a generic class has no unit in its name; a unit's dots
    become underscores }
  if (AType.OwningUnit <> '') and (Pos('<', AType.Name) < 0) then
  begin
    for I := 0 to Length(AType.OwningUnit) - 1 do
      if Copy(AType.OwningUnit, I, 1) = '.' then
        Result := Result + '_'
      else
        Result := Result + Copy(AType.OwningUnit, I, 1);
    Result := Result + '_' + CodegenMangle(AType.Name);
  end;
  if (Result = '') or (not FEnv.HasSymbol('typeinfo_' + Result)) then
    Result := CodegenMangle(AType.Name);
  if not FEnv.HasSymbol('typeinfo_' + Result) then
    Unsupported('type information of ' + AType.Name + ', which upstream did not emit');
end;

function TLowering.TypeInfoOf(AType: TTypeDesc): TMirOperand;
begin
  Result := B.R(B.SymAddr('typeinfo_' + ClassStem(AType)), mtPtr);
end;

{ TypeName.Create(Args): a zeroed instance with its vtable, one reference
  taken before the constructor's body runs, then the body.  While the
  arguments are evaluated and the body runs the instance is the frame's, so
  a constructor that raises has it released; afterwards the reference is
  the result's. }
function TLowering.LowerConstruct(AType: TTypeDesc; ADecl: TMethodDecl; AArgs: TObjectList;
  const AName: string): TMirOperand;
var
  RT: TRecordTypeDesc;
  Stem, Impl: string;
  Obj, Mark, Slot: Int;
begin
  if not (AType is TRecordTypeDesc) then
    Unsupported('constructor call on something that is not a class');
  RT := TRecordTypeDesc(AType);
  Stem := ClassStem(AType);
  if (not FEnv.HasSymbol('_FieldCleanup_' + Stem)) or
     (RT.HasVTable() and not FEnv.HasSymbol('vtable_' + Stem)) then
    Unsupported('constructor call of ' + AType.Name + ', whose symbols upstream did not emit');
  Slot := RT.FindVTableSlot('AfterConstruction');
  if Slot >= 0 then
  begin
    Impl := RT.VTableEntryAt(Slot).ImplName;
    if (Impl <> '') and (Impl <> 'TObject_AfterConstruction') and
       (Impl <> '$TObject_AfterConstruction') then
      Unsupported('constructor call of a class with AfterConstruction');
  end;
  if (ADecl <> nil) and (ADecl.ResolvedEmitName = '') then
    Unsupported('constructor ' + AName + ' with no resolved symbol');
  Obj := B.Call('_ClassAlloc', mtPtr,
    [B.Imm(RT.TotalSize(), mtI64), B.R(B.SymAddr('_FieldCleanup_' + Stem), mtPtr)]);
  if RT.HasVTable() then
    B.Store(mtPtr, B.R(B.SymAddr('vtable_' + Stem), mtPtr), B.R(Obj, mtPtr));
  B.Retain(ArcKindOf(AType), B.R(Obj, mtPtr));
  if ADecl <> nil then
  begin
    Mark := FHeld.Count;
    HoldTemp(B.R(Obj, mtPtr), AType);
    LowerCall(ADecl, AArgs, AName, B.R(Obj, mtPtr), False);
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(B.SlotAddr(FHeld.Strings[Mark]), mtPtr));
    FHeld.Delete(Mark);
  end;
  Result := B.R(Obj, mtPtr);
  FCallOwned := True;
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
  Mark: Int;
begin
  LT := AExpr.Left.ResolvedType;
  RT := AExpr.Right.ResolvedType;
  { a string that a call returned lives until the comparison is made }
  Mark := FHeld.Count;
  L := LowerExpr(AExpr.Left);
  if FOwned then
  begin
    if (LT = nil) or ((LT.Kind <> tyString) and (LT.Kind <> tyClass)) then
      Unsupported('comparison of a call''s managed result');
    HoldTemp(L, LT);
  end;
  R := LowerExpr(AExpr.Right);
  if FOwned then
  begin
    if (RT = nil) or ((RT.Kind <> tyString) and (RT.Kind <> tyClass)) or
       (FHeld.Count > Mark + 1) then
      Unsupported('comparison of a call''s managed result');
    HoldTemp(R, RT);
  end;
  if L.Typ <> R.Typ then
    Unsupported('comparison of operands of different kinds');
  if ((LT <> nil) and (LT.Kind = tyRecord)) or ((RT <> nil) and (RT.Kind = tyRecord)) then
    Unsupported('comparison of records');
  if (LT = nil) or (RT = nil) then
    Unsupported('comparison of untyped operands');
  if (LT.Kind = tyString) or (RT.Kind = tyString) then
  begin
    { by content; the runtime answers a Boolean }
    if (LT.Kind <> RT.Kind) or not (AExpr.Op in [boEQ, boNE]) then
      Unsupported('ordering of strings');
    Result := B.R(B.Call('_StringEquals', mtI8, [L, R]), mtI8);
    DropTemps(Mark);
    if AExpr.Op = boNE then
      Result := B.R(B.Binary(moXor, mtI8, Result, B.Imm(1, mtI8)), mtI8);
    Exit;
  end;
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
  { an object a call returned for the comparison goes once it is made, the
    left one first }
  DropTemps(Mark);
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
  if (L.Typ = mtPtr) and (R.Typ = mtI64) and ((AExpr.Op = boAdd) or (AExpr.Op = boSub)) and
     (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind in [tyPointer, tyPChar]) and
     (AExpr.Left.ResolvedType <> nil) and (AExpr.Left.ResolvedType.Kind in [tyPointer, tyPChar]) then
  begin
    { a pointer moved by a count of bytes: the semantic pass has already
      scaled the step of a typed pointer }
    if R.IsReg then
      R := B.R(B.Convert(moBitcast, mtPtr, R), mtPtr)
    else
      R := B.Imm(R.Value, mtPtr);
    if AExpr.Op = boAdd then
      Exit(B.R(B.Binary(moAdd, mtPtr, L, R), mtPtr));
    Exit(B.R(B.Binary(moSub, mtPtr, L, R), mtPtr));
  end;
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
  Fresh: Boolean;
begin
  FCallFresh := False;
  Result := nil;
  FCallOwned := False;
  if (ACall.LoweredCall <> nil) or ACall.IsIndirectCall or
     ACall.IsProcFieldCall or ACall.IsIntfConversion or ACall.IsBuiltinHasClassAttr or
     (ACall.AttrRTTIBuiltin <> '') then
    Unsupported('indirect call ' + ACall.Name);
  if ACall.ResolvedDecl <> nil then
  begin
    if ACall.IsImplicitSelfMethod then
      Result := LowerCall(TMethodDecl(ACall.ResolvedDecl), ACall.Args, ACall.Name,
        SelfValue(), TMethodDecl(ACall.ResolvedDecl).VTableSlot >= 0)
    else
      Result := LowerCall(TMethodDecl(ACall.ResolvedDecl), ACall.Args, ACall.Name);
    { an argument may have been a string the runtime made: the result is not }
    FCallFresh := False;
    if Result = nil then
      Unsupported('procedure ' + ACall.Name + ' used as a value');
    Exit;
  end;
  if ACall.ResolvesToUserRoutine or (ACall.Args.Count < 1) then
    Unsupported('call to built-in or unresolved routine ' + ACall.Name);
  Result := LowerBuiltin(ACall, Fresh);
  { what a cast or a built-in yields is not a reference a call handed over,
    whatever its argument was: it is owned only when the runtime made it }
  FCallOwned := Fresh;
  FCallFresh := Fresh;
end;

{ A string operand of a runtime routine.  One this routine owns is held
  until the routine returns. }
function TLowering.StringOperand(AExpr: TASTExpr): TMirOperand;
begin
  if (AExpr.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> tyString) then
    Unsupported('string built-in on something that is not a string');
  Result := LowerExpr(AExpr);
  if Result.Typ <> mtPtr then
    Unsupported('string built-in on something that is not a string');
  if FOwned then
    HoldTemp(Result, AExpr.ResolvedType);
end;

{ The runtime's string routines return a string nobody owns yet.  Taking
  the first reference at once makes it a value this routine owns, like a
  call's result: stored it is handed over, used it is released. }
function TLowering.FreshString(AReg: Int): TMirOperand;
begin
  B.Retain(akString, B.R(AReg, mtPtr));
  Result := B.R(AReg, mtPtr);
end;

function TLowering.LowerConcat(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
  Mark: Int;
begin
  Mark := FHeld.Count;
  L := StringOperand(AExpr.Left);
  R := StringOperand(AExpr.Right);
  Result := B.R(B.Call('_StringConcat', mtPtr, [L, R]), mtPtr);
  DropTemps(Mark);
  Result := FreshString(Result.Reg);
end;

{ S[I]: the byte at I, as an integer.  The index is checked against the
  length the string keeps before its bytes; nil is the empty string, so
  every index fails on it.  Left to right, except that a string free of
  calls is read after an index that may run code and could reassign it.  A
  string the expression owns lives to the end of the statement, and so does
  a borrowed one while the index runs code. }
function TLowering.LowerSubscript(AExpr: TStringSubscriptExpr): TMirOperand;
var
  S, Idx: TMirOperand;
  Len, Ch: Int;
  Fail, Check, Ok: string;
  Arr: TTypeDesc;
begin
  if (AExpr.StrExpr.ResolvedType <> nil) and (AExpr.IndexExpr <> nil) and
     (AExpr.StrExpr.ResolvedType.Kind in [tyDynArray, tyStaticArray]) then
  begin
    { an element of an array: the array, then the index and its check }
    if ExprMayCall(AExpr.IndexExpr) then
      Unsupported('array index that may call');
    S := ArrayStorage(AExpr.StrExpr, Arr);
    Idx := LowerInt(AExpr.IndexExpr, 'array index');
    Exit(LoadAt(ElemAddr(S, Arr, Idx), ElemTypeOf(Arr), 'array element'));
  end;
  if (AExpr.StrExpr.ResolvedType = nil) or (AExpr.StrExpr.ResolvedType.Kind <> tyString) or
     (AExpr.IndexExpr = nil) then
    Unsupported('subscript of something that is not a string');
  if ExprMayCall(AExpr.IndexExpr) and not ExprMayCall(AExpr.StrExpr) then
  begin
    Idx := LowerInt(AExpr.IndexExpr, 'string index');
    S := LowerExpr(AExpr.StrExpr);
    if FOwned or (S.Typ <> mtPtr) then
      Unsupported('subscript of an owned string free of calls');
  end
  else
  begin
    S := LowerExpr(AExpr.StrExpr);
    if S.Typ <> mtPtr then
      Unsupported('subscript of something that is not a string');
    if FOwned then
      HoldForStatement(S, AExpr.StrExpr.ResolvedType)
    else if ExprMayCall(AExpr.IndexExpr) then
    begin
      B.Retain(akString, Dup(S));
      HoldForStatement(S, AExpr.StrExpr.ResolvedType);
    end;
    Idx := LowerInt(AExpr.IndexExpr, 'string index');
  end;
  Fail := NewLabel('rngfail');
  Check := NewLabel('rngcheck');
  Ok := NewLabel('rngok');
  Branch(B.R(B.Compare(moICmp, mcNe, Dup(S), B.Imm(0, mtPtr)), mtI8), Check, Fail);
  StartBlock(Check);
  Len := B.Load(mtI64, B.R(B.Binary(moSub, mtPtr, Dup(S), B.Imm(8, mtPtr)), mtPtr));
  Branch(B.R(B.Compare(moICmp, mcULt, Dup(Idx), B.R(Len, mtI64)), mtI8), Ok, Fail);
  StartBlock(Fail);
  B.CallList('_Raise_RangeError', mtVoid, FNoArgs);
  Jump(Ok);
  StartBlock(Ok);
  Ch := B.Load(mtI8, B.R(B.Binary(moAdd, mtPtr, Dup(S),
    B.R(B.Convert(moBitcast, mtPtr, Dup(Idx)), mtPtr)), mtPtr));
  Result := B.R(B.Convert(moZExt, mtI64, B.R(Ch, mtI8)), mtI64);
end;

{ X in [A, B, C] with members known when compiling: the set is a mask and
  the test one of its bits.  An ordinal past the set's width, or negative,
  is not a member. }
function TLowering.LowerIn(AExpr: TBinaryExpr): TMirOperand;
var
  Lit: TArrayLiteralExpr;
  SetType: TSetTypeDesc;
  Mask: Int64;
  I, Res, Bit: Int;
  E: TASTExpr;
  L, M: TMirOperand;
  Inside, Done, Slot: string;
begin
  if (AExpr.Right.ResolvedType = nil) or (AExpr.Right.ResolvedType.Kind <> tySet) then
    Unsupported('in over something that is not a set');
  SetType := TSetTypeDesc(AExpr.Right.ResolvedType);
  if not (AExpr.Right is TArrayLiteralExpr) then
    Unsupported('in over a set that is not a literal');
  Lit := TArrayLiteralExpr(AExpr.Right);
  if SetType.IsJumbo() then
  begin
    { more than 64 members: a bitmap in the frame, filled member by member
      and asked through the runtime }
    L := LowerInt(AExpr.Left, 'in');
    Inc(FFormats);
    Slot := 'set' + IntToStr(FFormats);
    B.AddSlot(Slot, ((SetType.RawSize() + 7) div 8) * 8, 8);
    B.Call('memset', mtVoid, [B.R(B.SlotAddr(Slot), mtPtr), B.Imm(0, mtI64),
      B.Imm(SetType.RawSize(), mtI64)]);
    for I := 0 to Lit.Elements.Count - 1 do
    begin
      M := LowerInt(TASTExpr(Lit.Elements.Items[I]), 'set member');
      B.Call('_SetInclude', mtVoid, [B.R(B.SlotAddr(Slot), mtPtr), M]);
    end;
    Inside := NewLabel('inset');
    Done := NewLabel('insetdone');
    Res := B.Copy(mtI8, B.Imm(0, mtI8));
    Branch(B.R(B.Compare(moICmp, mcULt, Dup(L), B.Imm(SetType.BitCount, mtI64)), mtI8),
      Inside, Done);
    StartBlock(Inside);
    B.CopyTo(Res, mtI8, B.R(B.Call('_SetIn', mtI8,
      [B.R(B.SlotAddr(Slot), mtPtr), Dup(L)]), mtI8));
    Jump(Done);
    StartBlock(Done);
    Result := B.R(Res, mtI8);
    Exit;
  end;
  Mask := 0;
  for I := 0 to Lit.Elements.Count - 1 do
  begin
    E := TASTExpr(Lit.Elements.Items[I]);
    if E is TIntLiteral then
      Mask := Mask or (Int64(1) shl TIntLiteral(E).Value)
    else if (E is TIdentExpr) and TIdentExpr(E).IsConstant then
      Mask := Mask or (Int64(1) shl TIdentExpr(E).ConstValue)
    else
      Unsupported('set literal with a member computed at run time');
  end;
  L := LowerInt(AExpr.Left, 'in');
  Inside := NewLabel('inset');
  Done := NewLabel('insetdone');
  Res := B.Copy(mtI8, B.Imm(0, mtI8));
  Branch(B.R(B.Compare(moICmp, mcULt, L, B.Imm(SetType.BitCount, mtI64)), mtI8), Inside, Done);
  StartBlock(Inside);
  Bit := B.Binary(moAnd, mtI64,
    B.R(B.Binary(moLShr, mtI64, B.Imm(Mask, mtI64), Dup(L)), mtI64), B.Imm(1, mtI64));
  B.CopyTo(Res, mtI8, B.R(B.Compare(moICmp, mcNe, B.R(Bit, mtI64), B.Imm(0, mtI64)), mtI8));
  Jump(Done);
  StartBlock(Done);
  Result := B.R(Res, mtI8);
end;

{ Format(F, [A, B]): the runtime reads a block of (tag, value) pairs, tag 0
  for an integer and 1 for a string.  The block is a slot of the frame; a
  string element or a format string the expression owns is held until the
  call returns. }
function TLowering.LowerFormat(ACall: TFuncCallExpr): TMirOperand;
var
  Elems: TObjectList;
  First, N, I, Mark, Tag: Int;
  Fmt, V, Block: TMirOperand;
  Arg: TASTExpr;
  Slot: string;
begin
  if (ACall.Args.Count = 2) and (ACall.Args.Items[1] is TArrayLiteralExpr) then
  begin
    Elems := TArrayLiteralExpr(ACall.Args.Items[1]).Elements;
    First := 0;
  end
  else
  begin
    Elems := ACall.Args;
    First := 1;
  end;
  N := Elems.Count - First;
  Mark := FHeld.Count;
  Fmt := StringOperand(TASTExpr(ACall.Args.Items[0]));
  if N = 0 then
    Result := B.R(B.Call('_StringFormatN', mtPtr,
      [Fmt, B.Imm(0, mtPtr), B.Imm(0, mtI64)]), mtPtr)
  else
  begin
    { a block of this size no Format is filling, or a new one }
    Slot := '';
    for I := FFreeFmt.Count - 1 downto 0 do
      if Pos(IntToStr(N) + '|', FFreeFmt.Strings[I]) = 0 then
      begin
        Slot := Copy(FFreeFmt.Strings[I], Length(IntToStr(N)) + 1, 64);
        FFreeFmt.Delete(I);
        Break;
      end;
    if Slot = '' then
    begin
      Inc(FFormats);
      Slot := 'fmt' + IntToStr(FFormats);
      B.AddSlot(Slot, 16 * N, 8);
    end;
    for I := 0 to N - 1 do
    begin
      Arg := TASTExpr(Elems.Items[First + I]);
      if Arg.ResolvedType = nil then
        Unsupported('Format argument of an unresolved type');
      if Arg.ResolvedType.Kind = tyString then
      begin
        Tag := 1;
        V := StringOperand(Arg);
      end
      else if Arg.ResolvedType.Kind = tyBoolean then
      begin
        Tag := 0;
        V := LowerExpr(Arg);
        if V.Typ <> mtI8 then
          Unsupported('Format argument of another type');
        V := B.R(B.Convert(moZExt, mtI64, V), mtI64);
      end
      else if KindOf(Arg.ResolvedType) = vkInt then
      begin
        Tag := 0;
        V := LowerInt(Arg, 'Format argument');
      end
      else
        Unsupported('Format argument of another type');
      Block := B.R(B.SlotAddr(Slot), mtPtr);
      if I > 0 then
        Block := B.R(B.Binary(moAdd, mtPtr, Block, B.Imm(16 * I, mtPtr)), mtPtr);
      B.Store(mtI64, B.Imm(Tag, mtI64), Block);
      B.Store(V.Typ, V, B.R(B.Binary(moAdd, mtPtr, Dup(Block), B.Imm(8, mtPtr)), mtPtr));
    end;
    Result := B.R(B.Call('_StringFormatN', mtPtr,
      [Fmt, B.R(B.SlotAddr(Slot), mtPtr), B.Imm(N, mtI64)]), mtPtr);
    FFreeFmt.Add(IntToStr(N) + '|' + Slot);
  end;
  DropTemps(Mark);
  Result := FreshString(Result.Reg);
end;

function TLowering.LowerBuiltin(ACall: TFuncCallExpr; out AFresh: Boolean): TMirOperand;
var
  Arg, Arg2, Arg3: TMirOperand;
  ArgType, ArrType: TTypeDesc;
  Mark: Int;
  Name, Rtl: string;
begin
  Result := nil;
  AFresh := False;
  Name := LowerCase(ACall.Name);
  ArgType := TASTExpr(ACall.Args.Items[0]).ResolvedType;
  Mark := FHeld.Count;
  if (not ACall.IsTypeCast) and (Name = 'format') then
  begin
    Result := LowerFormat(ACall);
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (ACall.Args.Count = 2) and
     ((Name = 'sametext') or (Name = 'pos')) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    if Name = 'sametext' then
      Result := B.R(B.Call('_StringSameText', mtI8, [Arg, Arg2]), mtI8)
    else
      Result := B.R(B.Call('_StringPos', mtI64, [Arg, Arg2]), mtI64);
    DropTemps(Mark);
    Exit;
  end;
  if (not ACall.IsTypeCast) and (ACall.Args.Count = 3) and (Name = 'copy') and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := LowerInt(TASTExpr(ACall.Args.Items[1]), 'Copy');
    Arg3 := LowerInt(TASTExpr(ACall.Args.Items[2]), 'Copy');
    Result := B.R(B.Call('_StringCopy', mtPtr, [Arg, Arg2, Arg3]), mtPtr);
    DropTemps(Mark);
    Result := FreshString(Result.Reg);
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (ACall.Args.Count = 2) and (Name = 'ordat') and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    { the byte at an index, or what the runtime answers outside the string }
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := LowerInt(TASTExpr(ACall.Args.Items[1]), 'OrdAt');
    Result := B.R(B.Call('_OrdAt', mtI64, [Arg, Arg2]), mtI64);
    DropTemps(Mark);
    Exit;
  end;
  if IsIndexCheck(ACall) and (ACall.Args.Count = 3) and
     (ACall.Args.Items[1] is TIntLiteral) and (ACall.Args.Items[2] is TIntLiteral) then
  begin
    { the index of a static array, checked: its value is the index.  One
      unsigned compare of index - low against high - low rejects an index
      below the low bound too. }
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'array index');
    Rtl := NewLabel('rngfail');
    Name := NewLabel('rngok');
    Branch(B.R(B.Compare(moICmp, mcULe,
      B.R(B.Binary(moSub, mtI64, Dup(Arg),
        B.Imm(TIntLiteral(ACall.Args.Items[1]).Value, mtI64)), mtI64),
      B.Imm(TIntLiteral(ACall.Args.Items[2]).Value - TIntLiteral(ACall.Args.Items[1]).Value,
        mtI64)), mtI8), Name, Rtl);
    StartBlock(Rtl);
    B.CallList('_Raise_RangeError', mtVoid, FNoArgs);
    Jump(Name);
    StartBlock(Name);
    Exit(Dup(Arg));
  end;
  if ACall.Args.Count <> 1 then
    Unsupported('call to built-in or unresolved routine ' + ACall.Name);
  if (not ACall.IsTypeCast) and (ArgType <> nil) and
     (ArgType.Kind in [tyDynArray, tyStaticArray]) and
     ((Name = 'length') or (Name = 'high') or (Name = 'low')) then
  begin
    if ArgType.Kind = tyStaticArray then
    begin
      { constants: the array is not looked at }
      if Name = 'high' then
        Exit(B.Imm(TStaticArrayTypeDesc(ArgType).HighBound, mtI64));
      if Name = 'low' then
        Exit(B.Imm(TStaticArrayTypeDesc(ArgType).LowBound, mtI64));
      Exit(B.Imm(TStaticArrayTypeDesc(ArgType).HighBound -
        TStaticArrayTypeDesc(ArgType).LowBound + 1, mtI64));
    end;
    if Name = 'low' then
      Exit(B.Imm(0, mtI64));
    Arg := ArrayStorage(TASTExpr(ACall.Args.Items[0]), ArrType);
    Result := B.R(B.Call('_DynArrayLength', mtI64, [B.R(B.Load(mtPtr, Arg), mtPtr)]), mtI64);
    if Name = 'high' then
      Result := B.R(B.Binary(moSub, mtI64, Result, B.Imm(1, mtI64)), mtI64);
    Exit;
  end;
  if (not ACall.IsTypeCast) and (Name = 'sizeof') then
  begin
    { a constant: the operand is not evaluated }
    if ArgType = nil then
      Unsupported('SizeOf of something with no type');
    Exit(B.Imm(ArgType.ByteSize(), mtI64));
  end;
  if (not ACall.IsTypeCast) and (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    { the runtime's path and file routines over one string }
    Rtl := '';
    if Name = 'includetrailingpathdelimiter' then Rtl := '_IncludeTrailingPathDelimiter'
    else if Name = 'excludetrailingpathdelimiter' then Rtl := '_ExcludeTrailingPathDelimiter'
    else if Name = 'extractfilepath' then Rtl := '_ExtractFilePath'
    else if Name = 'extractfilename' then Rtl := '_ExtractFileName'
    else if Name = 'extractfiledir' then Rtl := '_ExtractFileDir'
    else if Name = 'extractfileext' then Rtl := '_ExtractFileExt'
    else if Name = 'readfile' then Rtl := '_ReadFile'
    else if (Name = 'getenvironmentvariable') or (Name = 'getenvvar') then Rtl := '_GetEnvVar';
    if Rtl <> '' then
    begin
      if (ACall.ResolvedType = nil) or (ACall.ResolvedType.Kind <> tyString) then
        Unsupported(ACall.Name + ' that does not give a string');
      Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
      Result := B.R(B.Call(Rtl, mtPtr, [Arg]), mtPtr);
      DropTemps(Mark);
      Result := FreshString(Result.Reg);
      AFresh := True;
      Exit;
    end;
    if (Name = 'fileexists') or (Name = 'directoryexists') then
    begin
      { the runtime answers 0 or 1 }
      if KindOf(ACall.ResolvedType) <> vkBool then
        Unsupported(ACall.Name + ' that does not give a Boolean');
      Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
      if Name = 'fileexists' then Rtl := '_FileExists' else Rtl := '_DirectoryExists';
      Result := B.R(B.Call(Rtl, mtI8, [Arg]), mtI8);
      DropTemps(Mark);
      Exit;
    end;
  end;
  if (not ACall.IsTypeCast) and
     ((Name = 'uppercase') or (Name = 'lowercase') or (Name = 'trim')) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    if Name = 'uppercase' then
      Result := B.R(B.Call('_StringUpperCase', mtPtr, [Arg]), mtPtr)
    else if Name = 'lowercase' then
      Result := B.R(B.Call('_StringLowerCase', mtPtr, [Arg]), mtPtr)
    else
      Result := B.R(B.Call('_StringTrim', mtPtr, [Arg]), mtPtr);
    DropTemps(Mark);
    Result := FreshString(Result.Reg);
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (Name = 'inttostr') and (KindOf(ArgType) = vkInt) then
  begin
    { the runtime's 32-bit routine reads the low half of its argument }
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'IntToStr');
    if ArgType.Kind in [tyInt64, tyUInt32] then
      Result := B.R(B.Call('_Int64ToStr', mtPtr, [Arg]), mtPtr)
    else if ArgType.Kind = tyUInt64 then
      Result := B.R(B.Call('_UInt64ToStr', mtPtr, [Arg]), mtPtr)
    else
      Result := B.R(B.Call('_IntToStr', mtPtr, [Arg]), mtPtr);
    Result := FreshString(Result.Reg);
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (Name = 'chr') and (KindOf(ArgType) = vkInt) and
     (ACall.ResolvedType <> nil) and (ACall.ResolvedType.Kind = tyString) then
  begin
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'Chr');
    Result := FreshString(B.Call('_Chr', mtPtr, [Arg]));
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and ((Name = 'strtoint') or (Name = 'strtoint64')) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    if Name = 'strtoint' then
      Result := B.R(B.Convert(moSExt, mtI64,
        B.R(B.Call('_StrToIntChecked', mtI32, [Arg]), mtI32)), mtI64)
    else
      Result := B.R(B.Call('_StrToInt64Checked', mtI64, [Arg]), mtI64);
    DropTemps(Mark);
    Exit;
  end;
  if ACall.IsTypeCast then
  begin
    { a cast between integer types re-extends the value from the target }
    if (ArgType <> nil) and (ACall.ResolvedType <> nil) and
       (ArgType.Kind in [tyClass, tyPointer, tyPChar, tyNil]) and
       (ACall.ResolvedType.Kind in [tyClass, tyPointer, tyPChar]) then
    begin
      { between class references and pointers the value is the same }
      Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if FOwned then
        Unsupported('cast of a call''s result to ' + ACall.Name);
      Exit;
    end;
    if (ArgType <> nil) and (ACall.ResolvedType <> nil) and
       (ArgType.Kind in [tyClass, tyPointer, tyPChar]) and
       (ACall.ResolvedType.Kind in [tyInt64, tyUInt64]) then
    begin
      { an address taken as a 64-bit integer }
      Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if FOwned or (Result.Typ <> mtPtr) then
        Unsupported('cast of a call''s result to ' + ACall.Name);
      if Result.IsReg then
        Result := B.R(B.Convert(moBitcast, mtI64, Result), mtI64)
      else
        Result := B.Imm(Result.Value, mtI64);
      Exit;
    end;
    if (ArgType <> nil) and (ACall.ResolvedType <> nil) and (KindOf(ArgType) = vkInt) and
       (ArgType.ByteSize() = 8) and (ACall.ResolvedType.Kind in [tyPointer, tyPChar]) then
    begin
      Result := LowerInt(TASTExpr(ACall.Args.Items[0]), 'cast');
      if Result.IsReg then
        Result := B.R(B.Convert(moBitcast, mtPtr, Result), mtPtr)
      else
        Result := B.Imm(Result.Value, mtPtr);
      Exit;
    end;
    if (KindOf(ArgType) <> vkInt) or (KindOf(ACall.ResolvedType) <> vkInt) then
      Unsupported('cast to ' + ACall.Name);
    Result := Narrow(LowerExpr(TASTExpr(ACall.Args.Items[0])), ACall.ResolvedType);
  end
  else if SameText(ACall.Name, 'Length') and (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    Mark := FHeld.Count;
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned then
      HoldTemp(Arg, ArgType);
    Result := B.R(B.Call('_StringLength', mtI64, [Arg]), mtI64);
    DropTemps(Mark);
  end
  else if SameText(ACall.Name, 'PChar') and (ArgType <> nil) and
          (ArgType.Kind in [tyPointer, tyPChar, tyNil, tyString]) then
  begin
    { the same address: of a string, where its bytes start.  No reference
      is taken, so a string made on the way is not accepted. }
    Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned then
      Unsupported('PChar of a call''s result');
  end
  else if SameText(ACall.Name, 'Pointer') and (ArgType <> nil) and
          (KindOf(ArgType) = vkInt) and (ArgType.ByteSize() = 8) then
  begin
    { a 64-bit integer taken as an address }
    Result := LowerInt(TASTExpr(ACall.Args.Items[0]), 'Pointer');
    if Result.IsReg then
      Result := B.R(B.Convert(moBitcast, mtPtr, Result), mtPtr)
    else
      Result := B.Imm(Result.Value, mtPtr);
  end
  else if SameText(ACall.Name, 'Pointer') and (ArgType <> nil) and
          (ArgType.Kind in [tyClass, tyPointer, tyPChar, tyNil, tyString]) then
  begin
    Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned then
      Unsupported('cast of a call''s result to Pointer');
  end
  else if SameText(ACall.Name, 'Ord') and (ACall.Args.Items[0] is TStringLiteral) and
          (Length(TStringLiteral(ACall.Args.Items[0]).Value) = 1) then
    Result := B.Imm(Ord(TStringLiteral(ACall.Args.Items[0]).Value[0]), mtI64)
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
  MC: TMethodCallExpr;
  Inner: TMirOperand;
  Owned: Boolean;
  Lbl: string;
  Fresh: Boolean;
begin
  Result := nil;
  Owned := False;
  Fresh := False;
  if AExpr is TIntLiteral then
  begin
    if (AExpr.ResolvedType <> nil) and (KindOf(AExpr.ResolvedType) <> vkInt) then
      Unsupported('integer literal of type ' + AExpr.ResolvedType.Name);
    Result := B.Imm(TIntLiteral(AExpr).Value, mtI64);
  end
  else if AExpr is TStringLiteral then
  begin
    if TStringLiteral(AExpr).IsCharCoerce then
      Result := B.Imm(TStringLiteral(AExpr).CharOrdValue, mtI64)
    else
    begin
      { an immortal string of upstream's pool: the value points past the
        24-byte header }
      if (AExpr.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> tyString) or (FEnv = nil) then
        Unsupported('string literal that is not a string');
      Lbl := FEnv.StringLabel(TStringLiteral(AExpr).Value);
      if Lbl = '' then
        Unsupported('string literal upstream did not pool');
      Result := B.R(B.Binary(moAdd, mtPtr, B.R(B.SymAddr(Lbl), mtPtr), B.Imm(24, mtPtr)), mtPtr);
    end;
  end
  else if AExpr is TIsExpr then
  begin
    if (TIsExpr(AExpr).ResolvedTargetType = nil) or
       (TIsExpr(AExpr).ResolvedTargetType.Kind <> tyClass) then
      Unsupported('is with a target that is not a class');
    Inner := LowerExpr(TIsExpr(AExpr).Obj);
    if FOwned or (Inner.Typ <> mtPtr) then
      Unsupported('is on a call''s result');
    Result := B.R(B.Call('_IsInstance', mtI8,
      [Inner, TypeInfoOf(TIsExpr(AExpr).ResolvedTargetType)]), mtI8);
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
      else if (Id.ResolvedType <> nil) and (Id.ResolvedType.Kind = tyString) and (FEnv <> nil) then
      begin
        { a string constant is the pooled literal of its value }
        Lbl := FEnv.StringLabel(Id.ConstString);
        if Lbl = '' then
          Unsupported('string constant ' + Id.Name + ' upstream did not pool');
        Result := B.R(B.Binary(moAdd, mtPtr, B.R(B.SymAddr(Lbl), mtPtr), B.Imm(24, mtPtr)), mtPtr);
      end
      else
        Unsupported('constant ' + Id.Name);
    end
    else if Id.IsImplicitSelf then
    begin
      if (Id.ImplicitFieldInfo = nil) or TFieldInfo(Id.ImplicitFieldInfo).IsWeak then
        Unsupported('weak field ' + Id.Name);
      Result := LoadAt(FieldAddr(SelfValue(), TFieldInfo(Id.ImplicitFieldInfo)),
        TFieldInfo(Id.ImplicitFieldInfo).TypeDesc, 'field');
    end
    else if Id.IsImplicitSelfMethod then
    begin
      if Id.ImplicitMethodDecl = nil then
        Unsupported('call to unresolved method ' + Id.Name);
      Result := LowerCall(TMethodDecl(Id.ImplicitMethodDecl), FNoArgs, Id.Name,
        SelfValue(), TMethodDecl(Id.ImplicitMethodDecl).VTableSlot >= 0);
      if Result = nil then
        Unsupported('procedure ' + Id.Name + ' used as a value');
      Owned := FCallOwned;
    end
    else if SameText(Id.Name, 'Self') and (FSelfReg >= 0) then
      Result := SelfValue()
    else
    begin
      V := FindVar(Id.Name);
      if Id.IsGlobal and (not Id.IsThreadVar) and (not Id.IsMetaclassRef) and
         (Id.QualifierUnit = '') and (Id.ResolvedType <> nil) then
        { a module-level variable: a place at a fixed address, read like a
          field.  What it holds is borrowed. }
        Result := LoadAt(GlobalAddr(Id.Name), Id.ResolvedType, 'global variable')
      else
      begin
        if (V = nil) or Id.IsGlobal or Id.IsMetaclassRef or (Id.QualifierUnit <> '') then
          Unsupported('identifier ' + Id.Name + ' that is not a local or parameter');
        Result := ReadVar(V);
      end;
    end;
  end
  else if AExpr is TFieldAccessExpr then
  begin
    Result := LowerFieldAccess(TFieldAccessExpr(AExpr));
    if Result = nil then
      Unsupported('procedure ' + TFieldAccessExpr(AExpr).FieldName + ' used as a value');
    Owned := FCallOwned;
  end
  else if AExpr is TMethodCallExpr then
  begin
    MC := TMethodCallExpr(AExpr);
    if MC.IsMetaclassDispatch then Unsupported('call through a metaclass');
    if MC.IsGlobal then Unsupported('member of a global variable');
    if (MC.LoweredCall <> nil) or MC.IsBuiltinToString or
       MC.IsBuiltinInheritsFrom or MC.IsProcFieldCall then
      Unsupported('method call ' + MC.Name + ' of a kind not covered');
    if MC.IsStaticCall then
    begin
      { TypeName.Method(): a routine with no receiver }
      if (MC.ResolvedMethod = nil) or MC.IsConstructorCall or
         (not TMethodDecl(MC.ResolvedMethod).IsStatic) then
        Unsupported('class-level member');
      Result := LowerCall(TMethodDecl(MC.ResolvedMethod), MC.Args, MC.Name);
    end
    else if MC.IsConstructorCall then
      Result := LowerConstruct(MC.ResolvedClassType, TMethodDecl(MC.ResolvedMethod), MC.Args,
        MC.Name)
    else
      Result := LowerMemberCall(MC.ObjectName, MC.ObjExpr, nil, TMethodDecl(MC.ResolvedMethod),
        MC.Args, MC.Name);
    if Result = nil then
      Unsupported('procedure ' + MC.Name + ' used as a value');
    Owned := FCallOwned;
  end
  else if AExpr is TInheritedCallExpr then
  begin
    Result := LowerCall(TMethodDecl(TInheritedCallExpr(AExpr).ResolvedMethod),
      TInheritedCallExpr(AExpr).Args, TInheritedCallExpr(AExpr).Name, SelfValue());
    if Result = nil then
      Unsupported('procedure ' + TInheritedCallExpr(AExpr).Name + ' used as a value');
    Owned := FCallOwned;
  end
  else if (AExpr is TBinaryExpr) and (TBinaryExpr(AExpr).Op = boAdd) and
          (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyString) then
  begin
    Result := LowerConcat(TBinaryExpr(AExpr));
    Owned := True;
    Fresh := True;
  end
  else if (AExpr is TBinaryExpr) and (TBinaryExpr(AExpr).Op = boIn) then
    Result := LowerIn(TBinaryExpr(AExpr))
  else if AExpr is TStringSubscriptExpr then
    Result := LowerSubscript(TStringSubscriptExpr(AExpr))
  else if AExpr is TDerefExpr then
  begin
    { P^: what a typed pointer points at, read at its type's width.  Nothing
      counted is read this way. }
    if (TDerefExpr(AExpr).Expr.ResolvedType = nil) or
       (TDerefExpr(AExpr).Expr.ResolvedType.Kind <> tyPointer) or (AExpr.ResolvedType = nil) or
       IsManaged(AExpr.ResolvedType) then
      Unsupported('dereference of something that is not a pointer to a plain value');
    Inner := LowerExpr(TDerefExpr(AExpr).Expr);
    if FOwned or (Inner.Typ <> mtPtr) then
      Unsupported('dereference of a call''s result');
    Result := LoadAt(Inner, AExpr.ResolvedType, 'dereference');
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
    Owned := FCallOwned;
    Fresh := FCallFresh;
  end
  else
    Unsupported('expression ' + AExpr.ClassName);
  { A second opinion on who owns a managed value: upstream's own rule.  A
    string the runtime made is the one case it calls unowned, and there the
    reference is the one FreshString took. }
  if IsManaged(AExpr.ResolvedType) and (Result.Typ = mtPtr) and
     ((Owned and not Fresh) <> ArcExprOwnsRef(AExpr)) then
  begin
    Lbl := AExpr.ClassName;
    if AExpr is TFuncCallExpr then
      Lbl := 'the call to ' + TFuncCallExpr(AExpr).Name;
    Unsupported('ownership of ' + Lbl + ' that upstream sees differently');
  end;
  FOwned := Owned;
  FFresh := Fresh;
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
  Field: TFieldInfo;
  Owned: Boolean;
  Tail: TASTExpr;
  Mark: Int;
begin
  if AStmt.SetterCall <> nil then
  begin
    LowerStmt(AStmt.SetterCall);
    Exit;
  end;
  if AStmt.IsWeakLhs then
    Unsupported('assignment to a weak variable');
  if AStmt.ImplicitSelfField <> nil then
  begin
    { a bare field name inside a method }
    Field := TFieldInfo(AStmt.ImplicitSelfField);
    if Field.IsWeak then
      Unsupported('weak field ' + Field.Name);
    Value := LowerExpr(AStmt.Expr);
    Owned := FOwned;
    StoreAt(FieldAddr(SelfValue(), Field), Field.TypeDesc, Value, Owned,
      Field.IsUnretained, 'field assignment');
    Exit;
  end;
  if AStmt.IsGlobal and (not AStmt.IsThreadVar) and (AStmt.QualifierUnit = '') and
     (not AStmt.IsUnretainedLhs) and (AStmt.ResolvedLhsType <> nil) then
  begin
    { the value first, then the store, with a field's rules }
    Value := LowerExpr(AStmt.Expr);
    Owned := FOwned;
    StoreAt(GlobalAddr(AStmt.Name), AStmt.ResolvedLhsType, Value, Owned, False,
      'assignment to a global variable');
    Exit;
  end;
  V := FindVar(AStmt.Name);
  if (V = nil) or AStmt.IsGlobal or AStmt.IsThreadVar or (AStmt.QualifierUnit <> '') then
    Unsupported('assignment to ' + AStmt.Name + ', which is not a local');
  if AStmt.IsUnretainedLhs then
    Unsupported('assignment to an unretained variable');
  Tail := InPlaceAppendTail(AStmt, FAppendReach);
  if (Tail <> nil) and (V.Slot <> '') and (not V.ByRef) and (V.Desc <> nil) and
     (V.Desc.Kind = tyString) and (Copy(V.Slot, 0, 2) <> 'p.') then
  begin
    { S := S + X on a string only its slot reaches: the runtime grows S in
      place when the slot holds the only reference, as upstream has it do.
      Concatenating instead copies the whole string at every step. }
    Mark := FHeld.Count;
    Value := StringOperand(Tail);
    B.Call('_StringAppend', mtVoid, [B.R(B.SlotAddr(V.Slot), mtPtr), Value]);
    DropTemps(Mark);
    Exit;
  end;
  Value := LowerExpr(AStmt.Expr);
  WriteVar(V, Value, FOwned, 'assignment');
end;

{ A field written as a place to store into: F inside a method, or Obj.F. }
function TLowering.IsFieldPlace(AExpr: TASTExpr): Boolean;
begin
  Result := ((AExpr is TIdentExpr) and TIdentExpr(AExpr).IsImplicitSelf) or
    (AExpr is TFieldAccessExpr);
end;

function ElemTypeOf(AArr: TTypeDesc): TTypeDesc;
begin
  if AArr.Kind = tyDynArray then
    Result := TDynArrayTypeDesc(AArr).ElementType
  else
    Result := TStaticArrayTypeDesc(AArr).ElementType;
end;

{ Where an array is kept: for a static array the address of its elements,
  for a dynamic one the address of the variable that points to them (nil
  when it is empty).  Only an array that is a field, so far. }
function TLowering.ArrayStorage(AExpr: TASTExpr; out AArr: TTypeDesc): TMirOperand;
var
  Field: TFieldInfo;
begin
  if not IsFieldPlace(AExpr) then
    Unsupported('array that is not a field');
  Result := FieldPlace(AExpr, 'array', Field);
  AArr := Field.TypeDesc;
  if (AArr = nil) or not (AArr.Kind in [tyDynArray, tyStaticArray]) or (ElemTypeOf(AArr) = nil) then
    Unsupported('subscript of something that is not an array');
end;

{ The address of element AIdx, after the range check upstream makes: a
  dynamic array must not be nil and the index must be below the length kept
  before its elements; a static array's index must be within its bounds. }
function TLowering.ElemAddr(AStorage: TMirOperand; AArr: TTypeDesc;
  AIdx: TMirOperand): TMirOperand;
var
  P, Rel: TMirOperand;
  Len, Size: Int;
  SA: TStaticArrayTypeDesc;
  Fail, Check, Ok: string;
begin
  if AArr.Kind = tyDynArray then
  begin
    Fail := NewLabel('rngfail');
    Ok := NewLabel('rngok');
    Size := ElemTypeOf(AArr).RawSize();
    Check := NewLabel('rngcheck');
    P := B.R(B.Load(mtPtr, AStorage), mtPtr);
    Branch(B.R(B.Compare(moICmp, mcNe, P, B.Imm(0, mtPtr)), mtI8), Check, Fail);
    StartBlock(Check);
    Len := B.Load(mtI64, B.R(B.Binary(moSub, mtPtr, Dup(P), B.Imm(8, mtPtr)), mtPtr));
    Branch(B.R(B.Compare(moICmp, mcULt, Dup(AIdx), B.R(Len, mtI64)), mtI8), Ok, Fail);
    Rel := AIdx;
  end
  else
  begin
    { the semantic pass has already put the check around the index (an
      index check, lowered as a built-in), or proved a constant in range }
    SA := TStaticArrayTypeDesc(AArr);
    Size := ElemTypeOf(AArr).ByteSize();
    P := AStorage;
    if SA.LowBound = 0 then
      Rel := AIdx
    else
      Rel := B.R(B.Binary(moSub, mtI64, Dup(AIdx), B.Imm(SA.LowBound, mtI64)), mtI64);
  end;
  if AArr.Kind = tyDynArray then
  begin
    StartBlock(Fail);
    B.CallList('_Raise_RangeError', mtVoid, FNoArgs);
    Jump(Ok);
    StartBlock(Ok);
  end;
  Result := B.R(B.Binary(moAdd, mtPtr, Dup(P), B.R(B.Convert(moBitcast, mtPtr,
    B.R(B.Binary(moMul, mtI64, Dup(Rel), B.Imm(Size, mtI64)), mtI64)), mtPtr)), mtPtr);
end;

{ Arr[I] := V for an array that is a field.  Upstream's order differs by
  kind and is kept: for a dynamic array the index, a first check, the value,
  then the array read again and checked again (the value may have replaced
  it); for a static array the value, then the index and its check. }
procedure TLowering.StoreElement(AField: TFieldAssignment; ASub: TStaticSubscriptAssign);
var
  Arr: TTypeDesc;
  Idx, Value, Addr: TMirOperand;
  Owned: Boolean;
  IndexExpr, ValueExpr: TASTExpr;

  function Storage(): TMirOperand;
  var
    Recv: TMirOperand;
    RecvType: TTypeDesc;
    Base: TFieldInfo;
  begin
    if ASub <> nil then
      Exit(FieldAddr(SelfValue(), ASub.ImplicitFieldInfo));
    Base := nil;
    if AField.IsImplicitSelf then
      Base := AField.ImplicitBaseInfo;
    Recv := LowerReceiver(AField.RecordName, AField.ObjExpr, Base, RecvType,
      GlobalKind(AField.IsGlobal, AField.IsClassAccess));
    if (not FRecvRecord) and not PlaceHolds(RecvType, AField.IsClassAccess) then
      Unsupported('element of an array field of a value that is not an object or a record');
    if FOwned then
      Unsupported('element of an array field of a call''s result');
    Result := FieldAddr(Recv, AField.FieldInfo);
  end;

begin
  if ASub <> nil then
  begin
    if (not ASub.IsImplicitSelf) or (ASub.ImplicitFieldInfo = nil) or (ASub.BaseExpr <> nil) or
       ASub.IsGlobal or ASub.IsVarParam or (ASub.PropWriteInfo <> nil) or
       (ASub.SetterCall <> nil) then
      Unsupported('element write to an array that is not a field');
    Arr := ASub.ImplicitFieldInfo.TypeDesc;
    IndexExpr := ASub.IndexExpr;
    ValueExpr := ASub.ValueExpr;
    if ASub.ImplicitFieldInfo.IsWeak then
      Unsupported('weak field ' + ASub.ArrayName);
  end
  else
  begin
    if (AField.FieldInfo = nil) or AField.IsClassVarWrite or AField.FieldInfo.IsWeak or
       ((AField.ObjExpr <> nil) and ExprMayCall(AField.ObjExpr)) or
       (AField.IsGlobal and (AField.IsImplicitSelf or (AField.ObjExpr <> nil))) then
      Unsupported('element write to field ' + AField.FieldName + ' of a kind not covered');
    Arr := AField.FieldInfo.TypeDesc;
    IndexExpr := AField.PropIndexExpr;
    ValueExpr := AField.Expr;
  end;
  if (Arr = nil) or not (Arr.Kind in [tyDynArray, tyStaticArray]) or (ElemTypeOf(Arr) = nil) then
    Unsupported('element write to something that is not an array');
  if (IndexExpr = nil) or ExprMayCall(IndexExpr) then
    Unsupported('array index that may call');
  if Arr.Kind = tyDynArray then
  begin
    Idx := LowerInt(IndexExpr, 'array index');
    ElemAddr(Storage(), Arr, Idx);
    Value := LowerExpr(ValueExpr);
    Owned := FOwned;
  end
  else
  begin
    Value := LowerExpr(ValueExpr);
    Owned := FOwned;
    Idx := LowerInt(IndexExpr, 'array index');
  end;
  Addr := ElemAddr(Storage(), Arr, Idx);
  StoreAt(Addr, ElemTypeOf(Arr), Value, Owned, False, 'array element');
end;

{ SetLength(Arr, N) on a dynamic array that is a field: the runtime gives
  the elements' new address, which replaces the old.  It needs a routine to
  retain and release elements that are counted. }
procedure TLowering.LowerSetLength(ACall: TProcCall);
var
  Arr, Elem: TTypeDesc;
  N, Storage, P: TMirOperand;
  New: Int;
  Hook: string;
begin
  if (ACall.Args.Count <> 2) or (TASTExpr(ACall.Args.Items[0]).ResolvedType = nil) or
     (TASTExpr(ACall.Args.Items[0]).ResolvedType.Kind <> tyDynArray) then
    Unsupported('SetLength of something that is not a dynamic array');
  N := LowerInt(TASTExpr(ACall.Args.Items[1]), 'SetLength');
  Storage := ArrayStorage(TASTExpr(ACall.Args.Items[0]), Arr);
  Elem := ElemTypeOf(Arr);
  Hook := '?';
  case ArcScopeExitReleaseKind(Elem) of
    arkNone:   Hook := '';
    arkString: Hook := '_DynElemsString';
    arkClass:  Hook := '_DynElemsClass';
  end;
  if Hook = '?' then
    Unsupported('SetLength of an array of ' + Elem.Name);
  P := B.R(B.Load(mtPtr, Storage), mtPtr);
  if Hook = '' then
    New := B.Call('_DynArraySetLength', mtPtr, [P, N, B.Imm(Elem.RawSize(), mtI64)])
  else
    New := B.Call('_DynArraySetLengthM', mtPtr, [P, N, B.Imm(Elem.RawSize(), mtI64),
      B.R(B.SymAddr(Hook), mtPtr)]);
  B.Store(mtPtr, B.R(New, mtPtr), Dup(Storage));
end;

{ Write and WriteLn: one runtime call for each argument, chosen by its type
  as upstream chooses it, to standard output or, after a leading StdErr, to
  standard error.  A string made for the occasion is released once written. }
procedure TLowering.LowerWrite(ACall: TProcCall; ANewline: Boolean);
var
  I, First: Int;
  Fd: Int64;
  Arg: TASTExpr;
  V: TMirOperand;
  Owned: Boolean;
  K: TTypeKind;
begin
  First := 0;
  Fd := 1;
  if (ACall.Args.Count > 0) and (ACall.Args.Items[0] is TIdentExpr) and
     SameText(TIdentExpr(ACall.Args.Items[0]).Name, 'StdErr') then
  begin
    First := 1;
    Fd := 2;
  end;
  for I := First to ACall.Args.Count - 1 do
  begin
    Arg := TASTExpr(ACall.Args.Items[I]);
    if Arg.ResolvedType = nil then
      Unsupported('Write of a value with no type');
    K := Arg.ResolvedType.Kind;
    if K = tyString then
    begin
      V := LowerExpr(Arg);
      Owned := FOwned;
      if V.Typ <> mtPtr then
        Unsupported('Write of a string that is not one');
      B.Call('_SysWriteStr', mtVoid, [B.Imm(Fd, mtI64), V]);
      if Owned then
        B.Release(akString, Dup(V));
    end
    else if K = tyBoolean then
    begin
      V := LowerExpr(Arg);
      if V.Typ <> mtI8 then
        Unsupported('Write of a Boolean that is not one');
      if V.IsReg then
        V := B.R(B.Convert(moZExt, mtI64, V), mtI64)
      else
        V := B.Imm(V.Value, mtI64);
      B.Call('_SysWriteBool', mtVoid, [B.Imm(Fd, mtI64), V]);
    end
    else if KindOf(Arg.ResolvedType) = vkInt then
    begin
      V := LowerInt(Arg, 'Write');
      if K in [tyUInt64, tyUInt32, tyWord] then
        B.Call('_SysWriteUInt64', mtVoid, [B.Imm(Fd, mtI64), V])
      else if K = tyInt64 then
        B.Call('_SysWriteInt64', mtVoid, [B.Imm(Fd, mtI64), V])
      else
        { the runtime reads the low 32 bits }
        B.Call('_SysWriteInt', mtVoid, [B.Imm(Fd, mtI64), V]);
    end
    else
      Unsupported('Write of a value of type ' + Arg.ResolvedType.Name);
  end;
  if ANewline then
    B.Call('_SysWriteNewline', mtVoid, [B.Imm(Fd, mtI64)]);
end;

function TLowering.IsGlobalPlace(AExpr: TASTExpr): Boolean;
begin
  Result := (AExpr is TIdentExpr) and TIdentExpr(AExpr).IsGlobal and
    (not TIdentExpr(AExpr).IsThreadVar) and (not TIdentExpr(AExpr).IsConstant) and
    (not TIdentExpr(AExpr).IsMetaclassRef) and (TIdentExpr(AExpr).QualifierUnit = '') and
    (AExpr.ResolvedType <> nil);
end;

{ The address of that field.  The object is one the routine borrows: a
  variable, Self, or a field reached from them. }
function TLowering.FieldPlace(AExpr: TASTExpr; const AWhat: string;
  out AField: TFieldInfo; AIndexed: Boolean = False): TMirOperand;
var
  FA: TFieldAccessExpr;
  Recv: TMirOperand;
  RecvType: TTypeDesc;
  Base: TFieldInfo;
begin
  if AExpr is TIdentExpr then
  begin
    AField := TFieldInfo(TIdentExpr(AExpr).ImplicitFieldInfo);
    if (AField = nil) or AField.IsWeak or AField.IsUnretained then
      Unsupported(AWhat + ' of a field that is weak or unretained');
    Exit(FieldAddr(SelfValue(), AField));
  end;
  FA := TFieldAccessExpr(AExpr);
  if FA.IsConstant or FA.IsMethodCall or (FA.PropRead <> nil) or
     ((FA.PropIndexExpr <> nil) and not AIndexed) or
     (FA.FieldInfo = nil) or (FA.LoweredSubscript <> nil) or
     (FA.IsGlobal and (FA.IsImplicitSelf or (FA.Base <> nil))) then
    Unsupported(AWhat + ' of a member that is not a field of a class instance');
  AField := FA.FieldInfo;
  if AField.IsWeak or AField.IsUnretained then
    Unsupported(AWhat + ' of a field that is weak or unretained');
  Base := nil;
  if FA.IsImplicitSelf then
    Base := FA.ImplicitBaseInfo;
  Recv := LowerReceiver(FA.RecordName, FA.Base, Base, RecvType,
    GlobalKind(FA.IsGlobal, FA.IsClassAccess));
  if (not FRecvRecord) and not PlaceHolds(RecvType, FA.IsClassAccess) then
    Unsupported('field of a value of type ' + RecvType.Name);
  if FOwned then
    Unsupported(AWhat + ' of a field of a call''s result');
  Result := FieldAddr(Recv, AField);
end;

{ Inc(V), Dec(V), with an optional step: the step is evaluated first. }
procedure TLowering.LowerIncDec(ACall: TProcCall; AIsInc: Boolean);
var
  V: TLocal;
  Step, Old, Addr: TMirOperand;
  Field: TFieldInfo;
  PlaceType: TTypeDesc;
  Op: TMirOp;
begin
  if (ACall.Args.Count >= 1) and (ACall.Args.Count <= 2) and (not ACall.IsPointerStepScaled) and
     (IsFieldPlace(TASTExpr(ACall.Args.Items[0])) or
      IsGlobalPlace(TASTExpr(ACall.Args.Items[0]))) then
  begin
    { a field or a global: its address is taken before the step is
      evaluated, and the store is at its type's width }
    if IsGlobalPlace(TASTExpr(ACall.Args.Items[0])) then
    begin
      Addr := GlobalAddr(TIdentExpr(ACall.Args.Items[0]).Name);
      PlaceType := TASTExpr(ACall.Args.Items[0]).ResolvedType;
    end
    else
    begin
      Addr := FieldPlace(TASTExpr(ACall.Args.Items[0]), 'Inc or Dec', Field);
      PlaceType := Field.TypeDesc;
    end;
    if KindOf(PlaceType) <> vkInt then
      Unsupported('Inc or Dec of something that is not an integer');
    if Addr.IsReg then
      Addr := B.R(B.Copy(mtPtr, Addr), mtPtr);
    if ACall.Args.Count = 2 then
      Step := LowerInt(TASTExpr(ACall.Args.Items[1]), 'step')
    else
      Step := B.Imm(1, mtI64);
    Old := LoadAt(Dup(Addr), PlaceType, 'place');
    if AIsInc then Op := moAdd else Op := moSub;
    StoreAt(Dup(Addr), PlaceType, B.R(B.Binary(Op, mtI64, Old, Step), mtI64), False,
      False, 'Inc or Dec');
    Exit;
  end;
  if (ACall.Args.Count >= 1) and (ACall.Args.Count <= 2) and
     (TASTExpr(ACall.Args.Items[0]) is TIdentExpr) and
     (not TIdentExpr(ACall.Args.Items[0]).IsGlobal) and
     (not TIdentExpr(ACall.Args.Items[0]).IsImplicitSelf) then
  begin
    V := FindVar(TIdentExpr(ACall.Args.Items[0]).Name);
    if (V <> nil) and (V.Desc <> nil) and (V.Desc.Kind in [tyPointer, tyPChar]) then
    begin
      { a pointer stepped by bytes: a typed pointer's step arrives scaled.
        With no step given it is one byte, which is right only for a pointer
        to bytes or to nothing in particular. }
      if ACall.Args.Count = 2 then
        Step := LowerInt(TASTExpr(ACall.Args.Items[1]), 'step')
      else
      begin
        if ACall.IsPointerStepScaled or ((V.Desc.Kind = tyPointer) and
           (TPointerTypeDesc(V.Desc).BaseType <> nil) and
           (TPointerTypeDesc(V.Desc).BaseType.ByteSize() <> 1)) then
          Unsupported('Inc or Dec of a typed pointer with no step');
        Step := B.Imm(1, mtI64);
      end;
      if Step.IsReg then
        Step := B.R(B.Convert(moBitcast, mtPtr, Step), mtPtr)
      else
        Step := B.Imm(Step.Value, mtPtr);
      Old := ReadVar(V);
      if AIsInc then Op := moAdd else Op := moSub;
      WriteVar(V, B.R(B.Binary(Op, mtPtr, Old, Step), mtPtr), False, 'Inc or Dec');
      Exit;
    end;
  end;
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
  EndFullExpression();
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
  NoteLoop();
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
  EndFullExpression();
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

procedure TLowering.NoteLoop;
begin
  SetLength(FLoopTry, FBreakTo.Count);
  FLoopTry[FBreakTo.Count - 1] := FTries.Count;
end;

procedure TLowering.PopExcFrame;
begin
  B.CallList('_PopExcFrame', mtVoid, FNoArgs);
end;

{ A jump out of the try statements deeper than ADepth: each frame comes
  off, the innermost first, and a finally block runs as it does at its own
  try statement, with only the statements around that one open. }
procedure TLowering.LeaveTries(ADepth: Int);
var
  Saved: TObjectList;
  Ctx: TTryCtx;
  I: Int;
begin
  if FTries.Count <= ADepth then
    Exit;
  Saved := TObjectList.Create(False);
  try
    while FTries.Count > ADepth do
    begin
      Ctx := TTryCtx(FTries.Items[FTries.Count - 1]);
      Saved.Add(Ctx);
      FTries.Delete(FTries.Count - 1);
      PopExcFrame();
      if Ctx.FinallyBody <> nil then
        LowerFinally(Ctx.FinallyBody);
    end;
    for I := Saved.Count - 1 downto 0 do
      FTries.Add(Saved.Items[I]);
  finally
    Saved.Free();
  end;
end;

{ One copy of a finally block.  A jump that would leave it is refused: on
  the exception path it drops the exception in flight. }
procedure TLowering.LowerFinally(ABody: TCompoundStmt);
var
  SavedLoops: Int;
begin
  SavedLoops := FFinallyLoops;
  FFinallyLoops := FBreakTo.Count;
  Inc(FInFinally);
  LowerStmts(ABody.Stmts);
  Dec(FInFinally);
  FFinallyLoops := SavedLoops;
  if not FOpen then
    StartBlock(NewLabel('dead'));
end;

{ The temporaries taken from entry AFirst of the log up to ALast were used
  inside a try body.  Where an exception comes back to this frame, one of
  them may still hold the reference of the evaluation the exception cut
  short.  A slot taken more than once in the body is released once; one
  that is free holds nil, and releasing it does nothing. }
procedure TLowering.ReleaseTempsSince(AFirst, ALast: Int);
var
  N, M: Int;
  Seen: Boolean;
begin
  for N := ALast - 1 downto AFirst do
  begin
    Seen := False;
    for M := N + 1 to ALast - 1 do
      if FTmpLog.Strings[M] = FTmpLog.Strings[N] then
        Seen := True;
    if not Seen then
      ReleaseTemp(FTmpLog.Strings[N], FTmpLogKinds[N]);
  end;
end;

{ Opens a try and its body's block.  Returns the length of the log of
  temporaries so far; AHandler is the label an exception enters.  The
  exception frame it took is in FLastExcSlot, for the caller to hand back
  when the whole statement is lowered. }
function TLowering.BeginTry(AFinally: TCompoundStmt; out AHandler: string): Int;
var
  Slot, Body: string;
  Ctx: TTryCtx;
begin
  if FFreeExc.Count > 0 then
  begin
    Slot := FFreeExc.Strings[FFreeExc.Count - 1];
    FFreeExc.Delete(FFreeExc.Count - 1);
  end
  else
  begin
    Inc(FExcSlots);
    Slot := 'exc' + IntToStr(FExcSlots);
    B.AddSlot(Slot, 512, 16);
  end;
  FLastExcSlot := Slot;
  Body := NewLabel('try');
  AHandler := NewLabel('caught');
  if not FOpen then
    StartBlock(NewLabel('dead'));
  B.TryBegin(Slot, Body, AHandler);
  FOpen := False;
  StartBlock(Body);
  Ctx := TTryCtx.Create();
  Ctx.FinallyBody := AFinally;
  FTryPool.Add(Ctx);
  FTries.Add(Ctx);
  Result := FTmpLog.Count;
end;

procedure TLowering.LowerTryFinally(AStmt: TTryFinallyStmt);
var
  Caught, Done, Exc: string;
  First, Last, E: Int;
begin
  Done := NewLabel('endtry');
  First := BeginTry(AStmt.FinallyBody, Caught);
  Exc := FLastExcSlot;
  LowerStmts(AStmt.TryBody.Stmts);
  FTries.Delete(FTries.Count - 1);
  Last := FTmpLog.Count;
  if not FOpen then
    StartBlock(NewLabel('dead'));
  PopExcFrame();
  LowerFinally(AStmt.FinallyBody);
  Jump(Done);
  { the exception path: the block runs, then the exception goes on }
  StartBlock(Caught);
  ReleaseTempsSince(First, Last);
  E := B.CallList('_CurrentException', mtPtr, FNoArgs);
  PopExcFrame();
  LowerFinally(AStmt.FinallyBody);
  B.Call('_Reraise', mtVoid, [B.R(E, mtPtr)]);
  Jump(Done);
  StartBlock(Done);
  FFreeExc.Add(Exc);
end;

procedure TLowering.LowerTryExcept(AStmt: TTryExceptStmt);
var
  Caught, Done, Match, Next, Exc: string;
  First, Last, E, I, T: Int;
  H: TExceptHandlerClause;
  V: TLocal;
  Addr: TMirOperand;
begin
  Done := NewLabel('endtry');
  First := BeginTry(nil, Caught);
  Exc := FLastExcSlot;
  LowerStmts(AStmt.TryBody.Stmts);
  FTries.Delete(FTries.Count - 1);
  Last := FTmpLog.Count;
  if not FOpen then
    StartBlock(NewLabel('dead'));
  PopExcFrame();
  Jump(Done);
  StartBlock(Caught);
  ReleaseTempsSince(First, Last);
  E := B.CallList('_CurrentException', mtPtr, FNoArgs);
  PopExcFrame();
  if AStmt.Handlers.Count = 0 then
  begin
    { a plain catch-all: the body runs, then the exception is dropped }
    if AStmt.ExceptBody = nil then
      Unsupported('try/except with no handler');
    FHandlerVars.Add('');
    LowerStmts(AStmt.ExceptBody.Stmts);
    FHandlerVars.Delete(FHandlerVars.Count - 1);
    B.Release(akClass, B.R(E, mtPtr));
    Jump(Done);
    StartBlock(Done);
    Exit;
  end;
  for I := 0 to AStmt.Handlers.Count - 1 do
  begin
    H := TExceptHandlerClause(AStmt.Handlers.Items[I]);
    if H.ResolvedType = nil then
      Unsupported('handler for an unresolved type ' + H.TypeName);
    Match := NewLabel('on');
    Next := NewLabel('noton');
    Branch(B.R(B.Call('_IsInstance', mtI8,
      [B.R(E, mtPtr), TypeInfoOf(H.ResolvedType)]), mtI8), Match, Next);
    StartBlock(Match);
    if H.VarName <> '' then
    begin
      { the reference in flight moves into the handler's variable, a local
        of the routine; what an earlier handler left there goes first }
      V := FindVar(H.VarName);
      if (V = nil) or (V.Slot = '') or V.ByRef or (V.Desc = nil) or (V.Desc.Kind <> tyClass) then
        Unsupported('handler variable ' + H.VarName + ' that is not a class local');
      Addr := B.R(B.SlotAddr(V.Slot), mtPtr);
      T := B.Load(mtPtr, Addr);
      B.Release(akClass, B.R(T, mtPtr));
      B.Store(mtPtr, B.R(E, mtPtr), Dup(Addr));
    end;
    FHandlerVars.Add(H.VarName);
    LowerStmts(H.Body.Stmts);
    FHandlerVars.Delete(FHandlerVars.Count - 1);
    if H.VarName = '' then
      B.Release(akClass, B.R(E, mtPtr));
    Jump(Done);
    StartBlock(Next);
  end;
  if AStmt.ElseBody <> nil then
  begin
    FHandlerVars.Add('');
    LowerStmts(AStmt.ElseBody.Stmts);
    FHandlerVars.Delete(FHandlerVars.Count - 1);
    B.Release(akClass, B.R(E, mtPtr));
  end
  else
    B.Call('_Reraise', mtVoid, [B.R(E, mtPtr)]);
  Jump(Done);
  StartBlock(Done);
  FFreeExc.Add(Exc);
end;

{ Obj.Free() releases the reference a variable or a field of Self holds,
  then clears it. }
procedure TLowering.LowerFree(AStmt: TMethodCallStmt);
var
  V: TLocal;
  Addr: TMirOperand;
  T: Int;
  Field: TFieldInfo;
begin
  if AStmt.IsGlobal or (AStmt.Args.Count <> 0) then
    Unsupported('Free of something that is not a local or a field of Self');
  if (AStmt.ObjExpr <> nil) and (not AStmt.IsImplicitSelf) and IsFieldPlace(AStmt.ObjExpr) then
  begin
    { a field of some object: the same release and clear, at its address }
    Addr := FieldPlace(AStmt.ObjExpr, 'Free', Field);
    if Field.IsWeak or (Field.TypeDesc = nil) or (Field.TypeDesc.Kind <> tyClass) then
      Unsupported('Free of a field that does not hold a class instance');
  end
  else if AStmt.IsImplicitSelf then
  begin
    if (AStmt.ImplicitBaseInfo = nil) or AStmt.ImplicitBaseInfo.IsWeak or
       AStmt.ImplicitBaseInfo.IsUnretained or (AStmt.ImplicitBaseInfo.TypeDesc = nil) or
       (AStmt.ImplicitBaseInfo.TypeDesc.Kind <> tyClass) then
      Unsupported('Free of a field that does not own a class instance');
    Addr := FieldAddr(SelfValue(), AStmt.ImplicitBaseInfo);
  end
  else
  begin
    V := nil;
    if AStmt.ObjExpr = nil then
      V := FindVar(AStmt.ObjectName);
    if (V = nil) or (V.Desc = nil) or (V.Desc.Kind <> tyClass) or
       ((V.Slot = '') and not V.ByRef) then
      Unsupported('Free of something that is not a local or a field of Self');
    if V.Slot <> '' then
      Addr := B.R(B.SlotAddr(V.Slot), mtPtr)
    else
      Addr := B.R(V.Reg, mtPtr);    { a var parameter: the caller's variable }
  end;
  T := B.Load(mtPtr, Addr);
  B.Release(akClass, B.R(T, mtPtr));
  B.Store(mtPtr, B.Imm(0, mtPtr), Dup(Addr));
end;

{ raise E: the exception in flight owns one reference - the one a call or a
  constructor hands over, or one taken on a borrowed value.  _Raise does
  not return; what follows it is never reached. }
procedure TLowering.LowerRaise(AStmt: TRaiseStmt);
var
  E: TMirOperand;
  V: TLocal;
  Cur: Int;
  Fetch, Send: string;
begin
  if AStmt.Expr = nil then
  begin
    { raise; sends on the exception being handled.  The handler's variable
      owns it, so the reference moves back out of the variable; one the
      body set to nil falls back to the runtime's current exception. }
    V := nil;
    if (FHandlerVars.Count > 0) and (FHandlerVars.Strings[FHandlerVars.Count - 1] <> '') then
    begin
      V := FindVar(FHandlerVars.Strings[FHandlerVars.Count - 1]);
      if (V = nil) or (V.Slot = '') then
        Unsupported('raise in a handler whose variable is not a local');
    end;
    if V = nil then
      Cur := B.CallList('_CurrentException', mtPtr, FNoArgs)
    else
    begin
      Cur := B.Copy(mtPtr, SlotValue(V.Slot));
      Fetch := NewLabel('rrcur');
      Send := NewLabel('rrsend');
      Branch(B.R(B.Compare(moICmp, mcNe, B.R(Cur, mtPtr), B.Imm(0, mtPtr)), mtI8), Send, Fetch);
      StartBlock(Fetch);
      B.CopyTo(Cur, mtPtr, B.R(B.CallList('_CurrentException', mtPtr, FNoArgs), mtPtr));
      Jump(Send);
      StartBlock(Send);
      B.Store(mtPtr, B.Imm(0, mtPtr), B.R(B.SlotAddr(V.Slot), mtPtr));
    end;
    B.Call('_Reraise', mtVoid, [B.R(Cur, mtPtr)]);
    Exit;
  end;
  if (AStmt.Expr.ResolvedType = nil) or (AStmt.Expr.ResolvedType.Kind <> tyClass) then
    Unsupported('raise of something that is not a class instance');
  E := LowerExpr(AStmt.Expr);
  if FStmtHeld.Count > 0 then
    Unsupported('raise of a value read through a temporary');
  if not FOwned then
    B.Retain(akClass, E);
  B.Call('_Raise', mtVoid, [Dup(E)]);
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
  Cond, Addr: TMirOperand;
  Call: TProcCall;
  MS: TMethodCallStmt;
  Base: TFieldInfo;
begin
  if AStmt = nil then
    Exit;
  if not FOpen then
    StartBlock(NewLabel('dead'));
  if (FEnv <> nil) and FEnv.WantLines and (AStmt.Line > 0) and
     not (AStmt is TCompoundStmt) then
    B.Line(AStmt.Line);
  if AStmt is TCompoundStmt then
    LowerStmts(TCompoundStmt(AStmt).Stmts)
  else if AStmt is TAssignment then
    LowerAssignment(TAssignment(AStmt))
  else if AStmt is TIfStmt then
  begin
    Cond := LowerCondition(TIfStmt(AStmt).Condition);
    EndFullExpression();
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
    EndFullExpression();
    Branch(Cond, Body, Done);
    StartBlock(Body);
    FBreakTo.Add(Done);
    FContinueTo.Add(Head);
    NoteLoop();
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
    NoteLoop();
    LowerStmt(TRepeatStmt(AStmt).Body);
    FBreakTo.Delete(FBreakTo.Count - 1);
    FContinueTo.Delete(FContinueTo.Count - 1);
    Jump(Head);
    StartBlock(Head);
    Cond := LowerCondition(TRepeatStmt(AStmt).Condition);
    EndFullExpression();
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
    if FInFinally > 0 then
      Unsupported('Exit inside a finally block');
    LeaveTries(0);
    Jump('exit');
  end
  else if AStmt is TBreakStmt then
  begin
    if FBreakTo.Count = 0 then
      Unsupported('Break outside a loop');
    if (FInFinally > 0) and (FBreakTo.Count <= FFinallyLoops) then
      Unsupported('Break out of a finally block');
    LeaveTries(FLoopTry[FBreakTo.Count - 1]);
    Jump(FBreakTo.Strings[FBreakTo.Count - 1]);
  end
  else if AStmt is TContinueStmt then
  begin
    if FContinueTo.Count = 0 then
      Unsupported('Continue outside a loop');
    if (FInFinally > 0) and (FBreakTo.Count <= FFinallyLoops) then
      Unsupported('Continue out of a finally block');
    LeaveTries(FLoopTry[FBreakTo.Count - 1]);
    Jump(FContinueTo.Strings[FContinueTo.Count - 1]);
  end
  else if AStmt is TProcCall then
  begin
    Call := TProcCall(AStmt);
    if (Call.LoweredCall <> nil) or Call.IsIndirectCall or Call.IsProcFieldCall then
      Unsupported('indirect call ' + Call.Name);
    if (Call.ResolvedDecl = nil) and (not Call.ResolvesToUserRoutine) and
       SameText(Call.Name, 'Inc') then
      LowerIncDec(Call, True)
    else if (Call.ResolvedDecl = nil) and (not Call.ResolvesToUserRoutine) and
            SameText(Call.Name, 'Dec') then
      LowerIncDec(Call, False)
    else if (Call.ResolvedDecl = nil) and (not Call.ResolvesToUserRoutine) and
            SameText(Call.Name, 'SetLength') then
      LowerSetLength(Call)
    else if IsBuiltinCall(Call, 'WriteLn') then
      LowerWrite(Call, True)
    else if IsBuiltinCall(Call, 'Write') then
      LowerWrite(Call, False)
    else if Call.IsImplicitSelfMethod and (Call.ResolvedDecl <> nil) then
      DiscardResult(LowerCall(TMethodDecl(Call.ResolvedDecl), Call.Args, Call.Name,
        SelfValue(), TMethodDecl(Call.ResolvedDecl).VTableSlot >= 0),
        TMethodDecl(Call.ResolvedDecl))
    else
    begin
      Cond := LowerCall(TMethodDecl(Call.ResolvedDecl), Call.Args, Call.Name);
      DiscardResult(Cond, TMethodDecl(Call.ResolvedDecl));
    end;
  end
  else if AStmt is TFieldAssignment then
    LowerFieldAssignment(TFieldAssignment(AStmt))
  else if AStmt is TMethodCallStmt then
  begin
    MS := TMethodCallStmt(AStmt);
    if MS.IsConstructorCall then Unsupported('constructor call');
    if MS.IsGlobal then Unsupported('member of a global variable');
    if (MS.LoweredCall <> nil) or MS.IsBuiltinToString or MS.IsMetaclassDispatch or
       MS.IsProcFieldCall then
      Unsupported('method call ' + MS.Name + ' of a kind not covered');
    if MS.IsStaticCall then
    begin
      if (MS.ResolvedMethod = nil) or (not TMethodDecl(MS.ResolvedMethod).IsStatic) then
        Unsupported('class-level member');
      DiscardResult(LowerCall(TMethodDecl(MS.ResolvedMethod), MS.Args, MS.Name),
        TMethodDecl(MS.ResolvedMethod));
    end
    else if (MS.ResolvedMethod = nil) and SameText(MS.Name, 'Free') then
      LowerFree(MS)
    else
    begin
      Base := nil;
      if MS.IsImplicitSelf then
        Base := MS.ImplicitBaseInfo;
      Cond := LowerMemberCall(MS.ObjectName, MS.ObjExpr, Base, TMethodDecl(MS.ResolvedMethod),
        MS.Args, MS.Name);
      DiscardResult(Cond, TMethodDecl(MS.ResolvedMethod));
    end;
  end
  else if AStmt is TStaticSubscriptAssign then
    StoreElement(nil, TStaticSubscriptAssign(AStmt))
  else if AStmt is TPointerWriteStmt then
  begin
    { P^ := V: the value, then the pointer, stored at the pointed type's
      width.  Nothing counted and no whole record is written this way. }
    if (TPointerWriteStmt(AStmt).BaseTy = nil) or IsManaged(TPointerWriteStmt(AStmt).BaseTy) or
       (TPointerWriteStmt(AStmt).BaseTy.Kind = tyRecord) then
      Unsupported('write through a pointer to something that is not a plain value');
    Cond := LowerExpr(TPointerWriteStmt(AStmt).ValExpr);
    if FOwned then
      Unsupported('write of a call''s result through a pointer');
    Addr := LowerExpr(TPointerWriteStmt(AStmt).PtrExpr);
    if FOwned or (Addr.Typ <> mtPtr) then
      Unsupported('write through something that is not a pointer');
    StoreAt(Addr, TPointerWriteStmt(AStmt).BaseTy, Cond, False, False, 'write through a pointer');
  end
  else if AStmt is TRaiseStmt then
    LowerRaise(TRaiseStmt(AStmt))
  else if AStmt is TTryFinallyStmt then
    LowerTryFinally(TTryFinallyStmt(AStmt))
  else if AStmt is TTryExceptStmt then
    LowerTryExcept(TTryExceptStmt(AStmt))
  else if (AStmt is TInheritedCallStmt) and (TInheritedCallStmt(AStmt).ResolvedMethod = nil) then
  begin
    { inherited on a method TObject has no body for does nothing }
  end
  else if AStmt is TInheritedCallStmt then
  begin
    Cond := LowerCall(TMethodDecl(TInheritedCallStmt(AStmt).ResolvedMethod),
      TInheritedCallStmt(AStmt).Args, TInheritedCallStmt(AStmt).Name, SelfValue());
    DiscardResult(Cond, TMethodDecl(TInheritedCallStmt(AStmt).ResolvedMethod));
  end
  else
    Unsupported('statement ' + AStmt.ClassName);
  { a simple statement is done: a compound one has let go already }
  if FStmtHeld.Count > 0 then
    EndFullExpression();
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
    { a static method has no receiver }
    if (FDecl.OwnerTypeName <> '') and (not FDecl.IsStatic) then
      FSelfReg := B.AddParam(mtPtr);    { borrowed: the caller keeps it alive }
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
      if (V.Desc <> nil) and (V.Desc.Kind = tyRecord) and (not V.ByRef) and
         not IsPlainRecord(V.Desc) then
        Unsupported('parameter by value of a record with managed fields');
      if (V.Desc <> nil) and (V.Desc.Kind = tyRecord) then
      begin
        { a record arrives as an address.  By value or const, the routine
          works on a copy of its own, as upstream's does; var and out work
          on the caller's. }
        if not V.ByRef then
        begin
          B.AddSlot('r.' + FVarNames.Strings[I], ((V.Desc.RawSize() + 7) div 8) * 8, 8);
          J := B.SlotAddr('r.' + FVarNames.Strings[I]);
          B.Call('memcpy', mtVoid, [B.R(J, mtPtr), B.R(V.Reg, mtPtr),
            B.Imm(V.Desc.RawSize(), mtI64)]);
          V.Reg := J;
          V.ByRef := True;
        end;
      end
      else if V.Slot <> '' then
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
      if (V.Desc <> nil) and (V.Desc.Kind = tyRecord) and not IsPlainRecord(V.Desc) then
        Unsupported('local record with managed fields');
      if IsPlainRecord(V.Desc) then
      begin
        { a record local is a block of the frame, zero when the routine
          starts, reached through its address }
        B.AddSlot('r.' + FVarNames.Strings[I], ((V.Desc.RawSize() + 7) div 8) * 8, 8);
        V.Reg := B.SlotAddr('r.' + FVarNames.Strings[I]);
        V.ByRef := True;
        B.Call('memset', mtVoid, [B.R(V.Reg, mtPtr), B.Imm(0, mtI64),
          B.Imm(V.Desc.RawSize(), mtI64)]);
      end
      else if V.Slot = '' then
      begin
        T := ValueType(V.Desc, 'local');
        V.Reg := B.Copy(T, B.Imm(0, T));
      end;
    end;
    { a variable whose address a call takes lives in the frame, at its
      type's width, and is read and written through that address }
    if FAddrTaken <> nil then
      for I := 0 to FVars.Count - 1 do
      begin
        V := TLocal(FVars.Items[I]);
        if (V.Slot = '') and (not V.ByRef) and
           (FAddrTaken.IndexOf(FVarNames.Strings[I]) >= 0) then
        begin
          if (I < Params) and IsManaged(V.Desc) then
            Continue;     { a const reference: AddressArgument refuses it }
          B.AddSlot('a.' + FVarNames.Strings[I], 8, 8);
          T := ValueType(V.Desc, 'local');
          J := B.SlotAddr('a.' + FVarNames.Strings[I]);
          StoreAt(B.R(J, mtPtr), V.Desc, B.R(V.Reg, T), False, False, 'local');
          V.Reg := J;
          V.ByRef := True;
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

function TMirEnv.StringLabel(const AValue: string): string;
begin
  Result := '';
end;

function TMirEnv.GlobalLabel(const AName: string): string;
begin
  Result := '';
end;

function TMirEnv.HasSymbol(const AName: string): Boolean;
begin
  Result := False;
end;

function LowerRoutine(ADecl: TMethodDecl; AEnv: TMirEnv): TMirFunction;
var
  L: TLowering;
  Taken: TStringList;
  Done: Boolean;
begin
  Result := nil;
  Taken := TStringList.Create();
  try
    repeat
      Done := True;
      L := TLowering.Create(ADecl);
      L.FEnv := AEnv;
      L.FAddrTaken := Taken;
      try
        try
          Result := L.Run();
        except
          on E: EMirAddressTaken do
            Done := False;
        end;
      finally
        L.Free();
      end;
    until Done;
  finally
    Taken.Free();
  end;
end;

end.
