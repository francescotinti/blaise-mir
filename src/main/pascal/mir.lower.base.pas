{ blaise-mir — lowering: what every part of it shares. }
unit mir.lower.base;

{ The state of a routine being lowered and the helpers the rest is written
  with: types, blocks, variables, loads and stores with their reference
  counting, and the temporaries that hold owned values.  mir.lower says what
  is covered; the layers above this one are mir.lower.calls, mir.lower.expr
  and mir.lower.stmt. }

interface

uses
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen, blaise.codegen.arcshapes,
  mir.types, mir.instr, mir.build;

type
  EMirUnsupported = class(Exception);
  { internal: a variable turned out to have its address taken, and the
    routine is lowered again with that variable in the frame }
  EMirAddressTaken = class(Exception);

  { What the lowering asks of the program the routine is part of.  The
    string literals and the type information stay upstream's: a routine
    refers to them by the labels upstream gave them. }
  TMirEnv = class
  public
    { Asks for a line marker before each statement, for debug information. }
    WantLines: Boolean;
    WantVars: Boolean;            { the function is to say where each variable
                                    of the source lives }
    { Leaks are tracked (upstream's --debug): every object made by name is
      told to the runtime, with the unit and the line that made it. }
    TrackLeaks: Boolean;
    LeakUnit: string;
    { The label of the pooled literal AValue, '' when there is none. }
    function StringLabel(const AValue: string): string; virtual;
    function HasSymbol(const AName: string): Boolean; virtual;
    { A module-level variable of this name is declared [Weak]. }
    function WeakGlobal(const AName: string): Boolean; virtual;
    { The label of the module-level variable AName, '' unless exactly one
      label can be it.  When variables of several units have the name, the
      one upstream's body of ARoutine names. }
    function GlobalLabel(const AName, ARoutine: string): string; virtual;
    { The routine upstream made to retain and release the elements of the
      one array of records the routine ARoutine resizes; '' when it cannot
      be told. }
    function ElemHook(const ARoutine: string): string; virtual;
    { The same, for elements of the shape AShape (their size, then their
      counted fields as TMirSlot.Fields lists them), among the routines
      upstream's body of ARoutine names; '' when none is certain. }
    function ElemHookFor(const ARoutine, AShape: string): string; virtual;
    { A routine of the program's own for the elements of type AElem, made
      once the routines are lowered; '' when there will be none. }
    function OwnElemHook(AElem: TTypeDesc): string; virtual;
    { The table of methods upstream's body of ARoutine gives the objects it
      turns into interface values; '' unless it names exactly one. }
    function ItabHook(const ARoutine: string): string; virtual;
    { The table of methods the class AClass answers the interface AIntf
      with, in the routine ARoutine; '' when it is not certain. }
    function ItabFor(AClass, AIntf: TTypeDesc; const ARoutine: string): string; virtual;
    { The label of the thread variable AName, '' unless exactly one label
      can be it. }
    function ThreadLabel(const AName, ARoutine: string): string; virtual;
  end;

  { Statements that are no routine's body: the program's own, a unit's
    initialization or finalization.  What the routine made of them does
    before and after is not in the statements: the section says. }
  TMirSection = class
  public
    Name: string;                 { the symbol the routine takes }
    IsMain: Boolean;              { the program's: two parameters, returns 0 }
    Arg0, Arg1: Int;              { main's parameters, as the lowering made them }
    HandlerNames: TStringList;    { the handler variables met, as written }
    HandlerGlobals: TStringList;  { the labels of the handler variables met,
                                    in order: module-level here, since the
                                    statements have no routine to own them }
    constructor Create();
    destructor Destroy; override;
    procedure Before(B: TMirBuilder); virtual;
    procedure After(B: TMirBuilder); virtual;
  end;

  TValKind = (vkNone, vkInt, vkBool, vkPtr, vkFloat, vkF32);

  { A try statement being lowered: the finally block a jump out of it has to
    run, nil for a try/except. }
  TTryCtx = class
  public
    FinallyBody: TCompoundStmt;   { not owned }
  end;

  TLocal = class
  public
    Name: string;        { as the source spells it }
    Reg: Int;            { the value, or its address when ByRef }
    Desc: TTypeDesc;     { not owned }
    ByRef: Boolean;
    Slot: string;        { the managed slot that holds the value; '' for none }
    IsConst: Boolean;    { a const parameter kept in the frame: never written }
    Fields: string;      { for a record of the frame's with counted fields:
                           their kinds and offsets, as TMirSlot.Fields }
    Itab: Int;           { for an interface parameter: the register its
                           second word arrives in }
    IsOpen: Boolean;     { an open-array parameter: Reg is where its
                           elements start, the caller's and borrowed }
    High: Int;           { for one, the register its last index arrives in }
    Shared: Boolean;     { an interface a closure shares with its routine: a call
                           through it takes a reference of its own, as upstream's does }
    InEnv: Boolean;      { a local a closure of the routine uses: it lives in
                           the routine's environment, not in the frame }
    Weak: Boolean;       { a [Weak] object variable: a word of the frame or of
                           the environment that the runtime knows of; it is
                           read as it is and written only by _WeakAssign }
    RefParam: Boolean;   { a var or out parameter: Reg is the address of the
                           caller's variable }
    HasPlace: Boolean;   { a variable of the parent, in a nested routine }
    Place: Int;          { for one, the register its place arrived in }
  end;

  TLowerBase = class
  protected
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
    FFrontSlots: Int;             { the temporaries' slots, of a word or a record,
                                    come first in the frame's list and in the
                                    order they were taken: an unwinding gives
                                    them up in that order, before the variables,
                                    as upstream's does }
    FHeld: TStringList;           { slots of the temporaries held for the
                                    calls being lowered, innermost last }
    FHeldKinds: array of TMirArcKind;
    FStmtHeld: TStringList;       { slots of the temporaries that live until
                                    the statement, or its condition, is done }
    FStmtKinds: array of TMirArcKind;
    FSelfReg: Int;                { -1 outside a method }
    FWeakSelf: Int;               { where a closure's [Weak Self] is read from, each time; else -1 }
    FEnvReg: Int;                 { in a closure, the register its environment arrived in: a
                                    closure written inside it runs with the same one; else -1 }
    FWeakPlaceOk: Boolean;        { FieldPlace is asked for the address of a [Weak] field }
    FWeakIntfOk: Boolean;         { the interface words being asked for are only read: a weak
                                    field's are read as any other's, as upstream reads them }
    FClosPre: TMirOperand;        { where the closure a field is being given is kept, when the
                                    statement took it before the field's place }
    FEnvSlot: string;             { the frame slot that holds the environment
                                    the routine's closures run with; '' for
                                    none }
    FSelfPlace: Int;              { in a nested routine, the register the place
                                    of the parent's Self arrived in; -1 for none }
    FSelfSlot: string;            { the frame slot that holds Self, when a
                                    nested routine is handed its address }
    FCtorType: TTypeDesc;         { the next call is a constructor's: the instance
                                    is made once its arguments are evaluated }
    FCtorMeta: TMirOperand;
    FCtorLine: Int;
    FCtorSlot: string;
    FCtorObj: Int;
    FIntfDestReg: Int;            { the same for the next call that returns
                                    an interface: -1 when there is none }
    FRecDestReg: Int;             { the register with the address the next
                                    record-returning call writes its result
                                    to; -1 for a place of the frame's own }
    FGetterStatic: Boolean;       { the next member call is a property's
                                    getter upstream calls by its symbol,
                                    not through the vtable }
    FCalleeReg: Int;              { the routine's address the next indirect call
                                    goes through, already worked out; -1 for none }
    FGetterCall: Boolean;         { the next member call is a property's
                                    getter: an object a call handed over
                                    as its receiver is given back as soon
                                    as it returns }
    FRecTemps: Int;
    FCastOwned: Boolean;          { the cast just lowered carries the
                                    reference its operand's call handed over }
    FClosCall: Boolean;           { the call just lowered returned a closure,
                                    in two words of the frame }
    FNoRecvHold: Boolean;         { the operand of a raise is being lowered:
                                    no receiver is kept for a call in it, as
                                    upstream has it }
    FPinUnsafe: TStringList;      { locals an argument cannot be lent from
                                    as they are: address taken, or shared
                                    with a nested routine (upstream's
                                    FConstArgUnsafe) }
    FRecLate: string;             { those of them a call with no receiver
                                    written filled: upstream keeps what is
                                    read from such a record to the end of
                                    the statement, each between ';' }
    FRecLive: TStringList;        { the blocks of the frame that hold a record
                                    a call returned and the statement being
                                    lowered uses, as 'slot|size|fields' }
    FRecLog: TStringList;         { the blocks calls filled on the way to a place
                                    (CallViaTemp), in order: a try gives up
                                    those of its body where it catches }
    FRecAll: TStringList;         { every such block of the routine }
    FTries: TObjectList;          { the try statements open here, outermost
                                    first; not owning }
    FTryPool: TObjectList;        { owns every TTryCtx }
    FParked: array of Int;        { what a record's counted fields held, read by ParkFields }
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
    FNoArgs: TObjectList;
    procedure Unsupported(const AWhat: string);
    function ValueType(AType: TTypeDesc; const AWhat: string): TMirType;
    function OwnedType(AType: TTypeDesc; const AWhat: string): TMirType;
    procedure CheckSignature(ADecl: TMethodDecl; AIsCallee: Boolean);
    function RecordResultBySret(AType: TTypeDesc): Boolean;
    procedure RecordResultWords(AType: TTypeDesc; out ALo, AHi: TMirType);
    function LoadRecordResult(AType: TTypeDesc; APlace: Int; out AHi: TMirOperand): TMirOperand;
    procedure StoreRecordResult(AType: TTypeDesc; APlace, ALo: Int);
    function RecordFields(AType: TTypeDesc): string;
    procedure AddRecordFields(AType: TTypeDesc; ABase: Int; var AList: string);
    procedure RetainFields(const AFields: string; AAddr: Int);
    procedure ReleaseFields(const AFields: string; AAddr: Int);
    procedure ParkFields(const AFields: string; AAddr: Int);
    procedure ReleaseParked(const AFields: string);
    function NewRecordTemp(AType: TTypeDesc): Int;
    procedure DropRecordTemp(const AEntry: string);
    procedure FlushRecordTemps(AMark: Int);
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
    function NewTempKind(AValue: TMirOperand; AKind: TMirArcKind): string;
    procedure HoldKind(AValue: TMirOperand; AKind: TMirArcKind);
    procedure ReleaseTemp(const ASlot: string; AKind: TMirArcKind);
    procedure HoldTemp(AValue: TMirOperand; AType: TTypeDesc);
    procedure GiveBack(const ASlot: string; AKind: TMirArcKind);
    procedure DropTemps(AMark: Int);
    procedure HoldForStatement(AValue: TMirOperand; AType: TTypeDesc);
    function PinsStringArg(AExpr: TASTExpr; APinPlain: Boolean): Boolean;
    function RecvNameHeld(const AName: string): Boolean;
    function RecvHeld(const AName: string; AExpr: TASTExpr; AImplicitBase: TFieldInfo): Boolean;
    procedure EndFullExpression;
    procedure HoldKindForStatement(AValue: TMirOperand; AKind: TMirArcKind);
    function SelfValue: TMirOperand;
    function FieldAddr(ABase: TMirOperand; AField: TFieldInfo): TMirOperand;
    function GlobalAddr(const AName: string): TMirOperand;
    { In statements that are no routine's body: whether AName is a
      handler's variable, which upstream keeps at module level there
      without the semantic pass saying so. }
    function SectionGlobal(const AName: string): Boolean;
    function ThreadAddr(const AName: string): TMirOperand;
    function PlaceHolds(AType: TTypeDesc; AIsClassAccess: Boolean): Boolean;
    function FreshString(AReg: Int): TMirOperand;
    procedure LoseFresh(const AOp: TMirOperand);
    { Defined by the layers above, which call one another. }
    function LowerExpr(AExpr: TASTExpr): TMirOperand; virtual; abstract;
    function IsFieldPlace(AExpr: TASTExpr): Boolean; virtual; abstract;
    function IsGlobalPlace(AExpr: TASTExpr): Boolean; virtual; abstract;
    function IsThreadPlace(AExpr: TASTExpr): Boolean; virtual; abstract;
    function FieldPlace(AExpr: TASTExpr; const AWhat: string; out AField: TFieldInfo; AIndexed: Boolean = False): TMirOperand; virtual; abstract;
    function StringOperand(AExpr: TASTExpr): TMirOperand; virtual; abstract;
    function LowerInt(AExpr: TASTExpr; const AWhat: string): TMirOperand; virtual; abstract;
    function LowerFloat(AExpr: TASTExpr; const AWhat: string): TMirOperand; virtual; abstract;
    function LowerValueOf(AExpr: TASTExpr; ADest: TTypeDesc): TMirOperand; virtual; abstract;
    function ArrayStorage(AExpr: TASTExpr; out AArr: TTypeDesc): TMirOperand; virtual; abstract;
    function ElemAddr(AStorage: TMirOperand; AArr: TTypeDesc; AIdx: TMirOperand): TMirOperand; virtual; abstract;
    function OpenArrayVar(AExpr: TASTExpr): TLocal; virtual; abstract;
    function DynElemHook(AElem: TTypeDesc): string;
    function LowerDynLiteral(ALit: TArrayLiteralExpr): TMirOperand; virtual; abstract;
    function OpenElemCovered(AElem: TTypeDesc): Boolean;
    function OpenElemReached(AElem: TTypeDesc): Boolean;
  public
    FEnv: TMirEnv;                { not owned; may be nil }
    FSection: TMirSection;        { not owned; nil for a routine's body }
    FAddrTaken: TStringList;      { not owned: the variables, in lower case,
                                    whose address a call takes }
    constructor Create(ADecl: TMethodDecl);
    destructor Destroy; override;
  end;

{ The assembly symbol of a routine, as the upstream backend names it. }
function MirRoutineSymbol(ADecl: TMethodDecl): string;
function KindOf(AType: TTypeDesc): TValKind;
function RecordResultType(ALo: TMirType): TMirType;
function IsPlainRecord(AType: TTypeDesc): Boolean;
function IsMethodPtr(AType: TTypeDesc): Boolean;
function IsIntf(AType: TTypeDesc): Boolean;
function IsBigSet(AType: TTypeDesc): Boolean;
function IsPlainStaticArray(AType: TTypeDesc): Boolean;
function IsRefProc(AType: TTypeDesc): Boolean;
function EnvOnlySelf(ADecl: TMethodDecl): Boolean;
function EnvCovered(ADecl: TMethodDecl): Boolean;
function EnvRefusal(ADecl: TMethodDecl): string;
function IsIntfCall(AExpr: TASTExpr): Boolean;
function IsGetterRead(AExpr: TASTExpr): Boolean;
function IsIntfRecordCall(AExpr: TASTExpr): Boolean;
function EnvCleanupSymbol(ADecl: TMethodDecl): string;
function CountedArrayFields(AType: TTypeDesc): string;
function QuietIndex(AExpr: TASTExpr): Boolean;
function IsManaged(AType: TTypeDesc): Boolean;
function ArcKindOf(AType: TTypeDesc): TMirArcKind;
function ByteSizeOf(AType: TTypeDesc): Int;
function IsUnsignedType(AType: TTypeDesc): Boolean;
function IsWideType(AType: TTypeDesc): Boolean;
function IsNarrowInt(AType: TTypeDesc): Boolean;
function Is32BitType(AType: TTypeDesc): Boolean;
function StorageType(AType: TTypeDesc): TMirType;
function WrapConst(AValue: Int64; ABytes: Int; AUnsigned: Boolean): Int64;
function GlobalKind(AIsGlobal, AIsClassAccess: Boolean): Int;
function ElemTypeOf(AArr: TTypeDesc): TTypeDesc;

implementation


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
    tyDouble:
      Result := vkFloat;
    tySingle:
      { a 32-bit float: held, passed and converted to and from 64 bits,
        which is where every computation is done }
      Result := vkF32;
    tyPointer, tyPChar, tyNil, tyClass, tyString, tyDynArray, tyMetaClass:
      { a class reference is the address of the class's type information:
        a plain pointer, nothing counted }
      Result := vkPtr;
    tyProcedural:
      { a routine's address; a method pointer and a closure are two words }
      if not (TProceduralTypeDesc(AType).IsMethodPtr or
              TProceduralTypeDesc(AType).IsReference) then
        Result := vkPtr;
    tySet:
      { up to 64 members: a mask of 32 or 64 bits.  A wider one is a block
        of bytes the runtime works on, and is not covered. }
      if not TSetTypeDesc(AType).IsJumbo() then
        Result := vkInt;
  end;
end;

{ A record with nothing in it the runtime counts references to: copying it
  is copying its bytes. }
function IsPlainRecord(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and (AType.Kind = tyRecord) and
    not ArcTypeHasManagedContent(AType);
end;

{ 'procedure of object': two words, the routine's address and then the
  object it is called on.  The object is borrowed. }
function IsMethodPtr(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and (AType.Kind = tyProcedural) and
    TProceduralTypeDesc(AType).IsMethodPtr and not TProceduralTypeDesc(AType).IsReference;
end;

{ An interface value: two words, the object and then the table of the
  methods it answers the interface with.  A variable that holds one holds a
  reference to the object. }
function IsIntf(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and (AType.Kind = tyInterface);
end;

{ A set of more than 64 members: a bitmap of up to 32 bytes the runtime
  works on, held and passed as a fixed array of bytes is. }
function IsBigSet(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and (AType.Kind = tySet) and TSetTypeDesc(AType).IsJumbo();
end;

{ A fixed array of integers, Booleans or raw pointers: a block of bytes.
  A set of more than 64 members is one too: a block of the frame, copied
  by the routine that takes it, returned through the caller's buffer. }
function IsPlainStaticArray(AType: TTypeDesc): Boolean;
begin
  if IsBigSet(AType) then
    Exit(True);
  Result := (AType <> nil) and (AType.Kind = tyStaticArray) and
    (ElemTypeOf(AType) <> nil) and
    ((KindOf(ElemTypeOf(AType)) <> vkNone) or IsPlainRecord(ElemTypeOf(AType))) and
    (not (ElemTypeOf(AType).Kind in [tyClass, tyString, tyDynArray])) and
    not ArcTypeHasManagedContent(AType);
end;

{ 'reference to function': two words, the routine's address and then the
  environment it runs with, which the value keeps a reference to. }
function IsRefProc(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and (AType.Kind = tyProcedural) and
    TProceduralTypeDesc(AType).IsReference;
end;

{ Whether what the routine's closures share with it is nothing, or Self
  alone: no variable of the routine then lives in the environment. }
function EnvOnlySelf(ADecl: TMethodDecl): Boolean;
begin
  if (ADecl.BlockEnvTypes <> nil) and (ADecl.BlockEnvTypes.Count > 0) then
    Exit(False);
  if ADecl.EnvCaptured = nil then
    Exit(True);
  { a [Weak Self] goes through the runtime's table of weak places }
  Result := (ADecl.EnvCaptured.Count = 1) and SameText(ADecl.EnvCaptured.Strings[0], 'Self') and
    (ADecl.EnvType is TRecordTypeDesc) and
    (TRecordTypeDesc(ADecl.EnvType).FindField('Self') <> nil) and
    not TRecordTypeDesc(ADecl.EnvType).FindField('Self').IsWeak;
end;

{ Whether the environment of the routine's closures is one the IR builds:
  one for the whole routine, every name it shares a field of the record
  the semantic pass made. }
{ Whether AExpr is a call that returns an interface: to a routine of the
  program, or through an interface. }
function IsIntfCall(AExpr: TASTExpr): Boolean;
begin
  Result := False;
  if (AExpr is TFuncCallExpr) and (TFuncCallExpr(AExpr).ResolvedDecl <> nil) then
    Result := IsIntf(TMethodDecl(TFuncCallExpr(AExpr).ResolvedDecl).ResolvedReturnType)
  else if (AExpr is TMethodCallExpr) and (TMethodCallExpr(AExpr).ResolvedMethod <> nil) then
    Result := IsIntf(TMethodDecl(TMethodCallExpr(AExpr).ResolvedMethod).ResolvedReturnType)
  else if (AExpr is TMethodCallExpr) and (TMethodCallExpr(AExpr).ResolvedClassType <> nil) and
          (TMethodCallExpr(AExpr).ResolvedClassType.Kind = tyInterface) and
          (not TMethodCallExpr(AExpr).IsProcFieldCall) then
    Result := IsIntf(AExpr.ResolvedType)
  else if (AExpr is TFieldAccessExpr) and TFieldAccessExpr(AExpr).IsInterfaceCall then
    Result := IsIntf(AExpr.ResolvedType)
  else if (AExpr is TFuncCallExpr) and TFuncCallExpr(AExpr).IsIndirectCall and
          (TFuncCallExpr(AExpr).ResolvedProcType is TProceduralTypeDesc) then
    { a call through a variable that holds a routine or a closure }
    Result := IsIntf(TProceduralTypeDesc(TFuncCallExpr(AExpr).ResolvedProcType).ReturnType)
  else if (AExpr is TFuncCallExpr) and TFuncCallExpr(AExpr).IsProcFieldCall and
          (TFuncCallExpr(AExpr).ProcFieldInfo <> nil) and
          (TFuncCallExpr(AExpr).ProcFieldInfo.TypeDesc is TProceduralTypeDesc) then
    Result := IsIntf(TProceduralTypeDesc(TFuncCallExpr(AExpr).ProcFieldInfo.TypeDesc).ReturnType)
  else if (AExpr is TMethodCallExpr) and TMethodCallExpr(AExpr).IsProcFieldCall and
          (TMethodCallExpr(AExpr).ResolvedMethod = nil) then
    Result := IsIntf(AExpr.ResolvedType)
  else if (AExpr is TFieldAccessExpr) and (TFieldAccessExpr(AExpr).PropRead <> nil) and
          (TFieldAccessExpr(AExpr).PropReadDecl <> nil) and
          (TFieldAccessExpr(AExpr).PropIndexExpr = nil) and (not TFieldAccessExpr(AExpr).IsGlobal) then
    { a property read through its getter }
    Result := IsIntf(TMethodDecl(TFieldAccessExpr(AExpr).PropReadDecl).ResolvedReturnType)
  else if (AExpr is TIdentExpr) and TIdentExpr(AExpr).IsImplicitSelfMethod and
          (TIdentExpr(AExpr).ImplicitMethodDecl <> nil) then
    { a method of Self called by its bare name }
    Result := IsIntf(TMethodDecl(TIdentExpr(AExpr).ImplicitMethodDecl).ResolvedReturnType);
end;

{ Whether AExpr is a property read through its getter: a call. }
function IsGetterRead(AExpr: TASTExpr): Boolean;
begin
  Result := (AExpr is TFieldAccessExpr) and (TFieldAccessExpr(AExpr).PropRead <> nil) and
    (TFieldAccessExpr(AExpr).PropReadDecl <> nil) and (not TFieldAccessExpr(AExpr).IsGlobal);
end;

{ Whether AExpr is a call through an interface that returns a record. }
function IsIntfRecordCall(AExpr: TASTExpr): Boolean;
begin
  Result := (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyRecord) and
    (((AExpr is TMethodCallExpr) and (TMethodCallExpr(AExpr).ResolvedClassType <> nil) and
      (TMethodCallExpr(AExpr).ResolvedClassType.Kind = tyInterface) and
      (TMethodCallExpr(AExpr).ResolvedMethod = nil) and
      (not TMethodCallExpr(AExpr).IsProcFieldCall)) or
     ((AExpr is TFieldAccessExpr) and TFieldAccessExpr(AExpr).IsInterfaceCall));
end;

{ The routine upstream emits to clear the routine's environment. }
function EnvCleanupSymbol(ADecl: TMethodDecl): string;
begin
  Result := '_FieldCleanup_' + CodegenMangle(TRecordTypeDesc(ADecl.EnvType).Name);
end;

{ The counted fields of the record AType standing ABase bytes into a block,
  added to AList as AddRecordFields has them; False for a record with a
  field counted in a way that is not handled. }
function FlatRecordFields(AType: TTypeDesc; ABase: Int; var AList: string): Boolean;
var
  I: Int;
  F: TFieldInfo;
  RT: TRecordTypeDesc;
begin
  Result := True;
  RT := TRecordTypeDesc(AType);
  for I := 0 to RT.Fields.Count - 1 do
  begin
    F := TFieldInfo(RT.Fields.Items[I]);
    if (F.TypeDesc = nil) or not ArcTypeHasManagedContent(F.TypeDesc) then
      Continue;
    if F.TypeDesc.Kind = tyRecord then
    begin
      if F.IsWeak or F.IsUnretained or
         not FlatRecordFields(F.TypeDesc, ABase + F.Offset, AList) then
        Exit(False);
      Continue;
    end;
    if ArcTypeIsRefClosure(F.TypeDesc) and (not F.IsWeak) and (not F.IsUnretained) and
       (((ABase + F.Offset) mod 8) = 0) then
    begin
      { a closure: its environment, the second word }
      if AList <> '' then
        AList := AList + ' ';
      AList := AList + MirArcKindName(akClass) + ' ' + IntToStr(ABase + F.Offset + 8);
      Continue;
    end;
    if (not IsManaged(F.TypeDesc)) or F.IsWeak or F.IsUnretained or
       ArcTypeIsRefClosure(F.TypeDesc) or (((ABase + F.Offset) mod 8) <> 0) then
      Exit(False);
    if AList <> '' then
      AList := AList + ' ';
    AList := AList + MirArcKindName(ArcKindOf(F.TypeDesc)) + ' ' + IntToStr(ABase + F.Offset);
  end;
end;

{ Why the environment a closure runs with is not covered: '' when it is. }
function EnvRefusal(ADecl: TMethodDecl): string;
var
  I, J: Int;
  F: TFieldInfo;
  RT: TRecordTypeDesc;
  Flat: string;
begin
  Result := '';
  { an environment made anew each time a block is entered, for variables
    the block declares: one word each, or a record with nothing counted }
  if ADecl.BlockEnvTypes <> nil then
    for I := 0 to ADecl.BlockEnvTypes.Count - 1 do
    begin
      if not (ADecl.BlockEnvTypes.Items[I] is TRecordTypeDesc) then
        Exit('a block''s environment that is not a record');
      RT := TRecordTypeDesc(ADecl.BlockEnvTypes.Items[I]);
      for J := 0 to RT.Fields.Count - 1 do
      begin
        F := TFieldInfo(RT.Fields.Items[J]);
        if F.IsWeak or F.IsUnretained or (KindOf(F.TypeDesc) = vkNone) then
          Exit('a block''s variable ' + F.Name + ' of a kind not covered');
      end;
    end;
  if ADecl.EnvCaptured = nil then
    Exit;
  if not (ADecl.EnvType is TRecordTypeDesc) then
    Exit('an environment that is not a record');
  for I := 0 to ADecl.EnvCaptured.Count - 1 do
  begin
    F := TRecordTypeDesc(ADecl.EnvType).FindField(ADecl.EnvCaptured.Strings[I]);
    { a [Weak Self] is a place the runtime knows of (_WeakAssign) and
      clears; any other weak capture is not covered }
    if (F = nil) or (F.IsWeak and (not SameText(ADecl.EnvCaptured.Strings[I], 'Self')) and
       ((F.TypeDesc = nil) or (F.TypeDesc.Kind <> tyClass))) then
      Exit('a weak capture of ' + ADecl.EnvCaptured.Strings[I]);
    { a closure the routine shares is two words of the environment, which
      owns the reference to that closure's own environment }
    { an interface is its two words, the environment owning the object's
      reference; a record lives there with what it counts, which the
      environment's cleanup walks }
    Flat := '';
    if (not SameText(ADecl.EnvCaptured.Strings[I], 'Self')) and
       (F.IsUnretained or ((KindOf(F.TypeDesc) = vkNone) and (not IsPlainRecord(F.TypeDesc)) and
        (not IsRefProc(F.TypeDesc)) and (not IsIntf(F.TypeDesc)) and
        { a 'procedure of object' is two words that own nothing; a fixed
          array with nothing counted in it is its bytes }
        (not IsMethodPtr(F.TypeDesc)) and
        (not ((F.TypeDesc <> nil) and (F.TypeDesc.Kind = tyStaticArray) and
              IsPlainStaticArray(F.TypeDesc))) and
        not ((F.TypeDesc <> nil) and (F.TypeDesc.Kind = tyRecord) and
             FlatRecordFields(F.TypeDesc, 0, Flat)))) then
    begin
      if F.TypeDesc <> nil then
        Exit('shared variable ' + F.Name + ' of type ' + F.TypeDesc.Name);
      Exit('shared variable ' + F.Name);
    end;
  end;
end;

function EnvCovered(ADecl: TMethodDecl): Boolean;
begin
  Result := EnvRefusal(ADecl) = '';
end;

{ For a fixed array of objects or strings that is not too long: its elements
  as the counted fields of a record, in order, which is how upstream walks
  them when the routine ends.  '' for any other type. }
function CountedArrayFields(AType: TTypeDesc): string;
var
  E: TTypeDesc;
  I, N: Int;
begin
  Result := '';
  if (AType = nil) or (AType.Kind <> tyStaticArray) then
    Exit;
  E := ElemTypeOf(AType);
  if (E <> nil) and (E.Kind = tyRecord) and ArcTypeHasManagedContent(E) and (E.RawSize() > 0) and
     ((E.RawSize() mod 8) = 0) then
  begin
    { records that hold counted fields: every element's, where they stand }
    N := AType.RawSize() div E.RawSize();
    if (N < 1) or (N > 64) then
      Exit;
    for I := 0 to N - 1 do
      if not FlatRecordFields(E, I * E.RawSize(), Result) then
        Exit('');
    if MirFieldCount(Result) > 128 then
      Result := '';
    Exit;
  end;
  if (E <> nil) and (E.Kind = tyDynArray) and (E.RawSize() = 8) and
     (ElemTypeOf(E) <> nil) and not ArcTypeHasManagedContent(ElemTypeOf(E)) then
  begin
    N := AType.RawSize() div 8;
    if (N < 1) or (N > 64) then
      Exit;
    for I := 0 to N - 1 do
    begin
      if I > 0 then
        Result := Result + ' ';
      Result := Result + MirArcKindName(akDynArray) + ' ' + IntToStr(I * 8);
    end;
    Exit;
  end;
  if (E = nil) or not (E.Kind in [tyClass, tyString]) or (E.RawSize() <> 8) then
    Exit;
  N := AType.RawSize() div 8;
  if (N < 1) or (N > 64) then
    Exit;
  for I := 0 to N - 1 do
  begin
    if I > 0 then
      Result := Result + ' ';
    Result := Result + MirArcKindName(ArcKindOf(E)) + ' ' + IntToStr(I * 8);
  end;
end;

{ An index whose evaluation cannot change the array it indexes: free of
  calls, or calling only Length, Ord, High, Low, SizeOf, a conversion
  between integers or the check of another index.  Upstream reads the
  array before such an index and this reads it after, which only a call
  that replaced the array could tell apart. }
function QuietIndex(AExpr: TASTExpr): Boolean;
var
  FC: TFuncCallExpr;
  I: Int;
  N: string;
begin
  if not ExprMayCall(AExpr) then
    Exit(True);
  if AExpr is TBinaryExpr then
    Exit((TBinaryExpr(AExpr).LoweredCall = nil) and QuietIndex(TBinaryExpr(AExpr).Left) and
      QuietIndex(TBinaryExpr(AExpr).Right));
  if IsIndexCheck(AExpr) then
    Exit(QuietIndex(TASTExpr(TFuncCallExpr(AExpr).Args.Items[0])));
  if not (AExpr is TFuncCallExpr) then
    Exit(False);
  FC := TFuncCallExpr(AExpr);
  if (FC.ResolvedDecl <> nil) or FC.IsIndirectCall or FC.IsProcFieldCall or
     FC.ResolvesToUserRoutine or (FC.Args.Count <> 1) then
    Exit(False);
  N := LowerCase(FC.Name);
  if FC.IsTypeCast then
  begin
    if (KindOf(FC.ResolvedType) <> vkInt) or
       (KindOf(TASTExpr(FC.Args.Items[0]).ResolvedType) <> vkInt) then
      Exit(False);
  end
  else if not ((N = 'length') or (N = 'ord') or (N = 'high') or (N = 'low') or (N = 'sizeof')) then
    Exit(False);
  for I := 0 to FC.Args.Count - 1 do
    if not QuietIndex(TASTExpr(FC.Args.Items[I])) then
      Exit(False);
  Result := True;
end;

{ A value the frame owns a reference to once it is stored. }
function IsManaged(AType: TTypeDesc): Boolean;
begin
  { a dynamic array is counted like a string: its block has a count, and a
    variable that holds it holds a reference }
  Result := (AType <> nil) and (AType.Kind in [tyClass, tyString, tyDynArray]);
end;

function ArcKindOf(AType: TTypeDesc): TMirArcKind;
begin
  if AType.Kind = tyString then
    Result := akString
  else if AType.Kind = tyDynArray then
    Result := akDynArray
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
    tySet:
      if TSetTypeDesc(AType).BitCount <= 32 then
        Result := 4
      else
        Result := 8;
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
  if KindOf(AType) = vkFloat then
    Exit(mtF64);
  if KindOf(AType) = vkF32 then
    Exit(mtF32);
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

function ElemTypeOf(AArr: TTypeDesc): TTypeDesc;
begin
  if AArr.Kind = tyDynArray then
    Result := TDynArrayTypeDesc(AArr).ElementType
  else if AArr.Kind = tyOpenArray then
    Result := TOpenArrayTypeDesc(AArr).ElementType
  else
    Result := TStaticArrayTypeDesc(AArr).ElementType;
end;

constructor TLowerBase.Create(ADecl: TMethodDecl);
var
  Taken: TStringList;
  I, J: Int;
begin
  FDecl := ADecl;
  FAppendReach := TStringList.Create();
  FRecLive := TStringList.Create();
  FRecAll := TStringList.Create();
  FRecLog := TStringList.Create();
  FAppendReach.CaseSensitive := False;
  CollectReachableLocals(ADecl, FAppendReach);
  FPinUnsafe := TStringList.Create();
  FPinUnsafe.CaseSensitive := True;
  FPinUnsafe.Sorted := True;
  FPinUnsafe.Duplicates := dupIgnore;
  if (ADecl <> nil) and (ADecl.Body <> nil) then
  begin
    Taken := CollectAddressTaken(ADecl.Body);
    for I := 0 to Taken.Count - 1 do
      FPinUnsafe.Add(Taken.Strings[I]);
    Taken.Free();
    for I := 0 to ADecl.Body.ProcDecls.Count - 1 do
      if TMethodDecl(ADecl.Body.ProcDecls.Items[I]).CapturedVars <> nil then
        for J := 0 to TMethodDecl(ADecl.Body.ProcDecls.Items[I]).CapturedVars.Count - 1 do
          FPinUnsafe.Add(TMethodDecl(ADecl.Body.ProcDecls.Items[I]).CapturedVars.Strings[J]);
  end;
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
  FSelfPlace := -1;
  FWeakSelf := -1;
  FWeakIntfOk := False;
  FWeakPlaceOk := False;
  FEnvReg := -1;
  FClosPre := nil;
  FEnvSlot := '';
  FRecDestReg := -1;
  FGetterStatic := False;
  FGetterCall := False;
  FCalleeReg := -1;
  FIntfDestReg := -1;
  FLabels := 0;
  FOpen := False;
end;

destructor TLowerBase.Destroy;
begin
  FNoArgs.Free();
  FFreeStr.Free();
  FFreeCls.Free();
  FTmpLog.Free();
  FFreeFmt.Free();
  FFreeExc.Free();
  FAppendReach.Free();
  FPinUnsafe.Free();
  FRecLive.Free();
  FRecAll.Free();
  FRecLog.Free();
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

procedure TLowerBase.Unsupported(const AWhat: string);
begin
  raise EMirUnsupported.Create(AWhat);
end;

function TLowerBase.ValueType(AType: TTypeDesc; const AWhat: string): TMirType;
begin
  Result := mtVoid;
  { a record is handled through its address }
  if (AType <> nil) and (AType.Kind = tyRecord) then
    Exit(mtPtr);
  case KindOf(AType) of
    vkInt:  Result := mtI64;
    vkBool: Result := mtI8;
    vkPtr:  Result := mtPtr;
    vkFloat: Result := mtF64;
    vkF32:  Result := mtF32;
  else
    if AType = nil then
      Unsupported(AWhat + ' with no resolved type')
    else
      Unsupported(AWhat + ' of type ' + AType.Name);
  end;
end;

{ The type of a value the routine stores or returns. }
function TLowerBase.OwnedType(AType: TTypeDesc; const AWhat: string): TMirType;
begin
  Result := ValueType(AType, AWhat);
end;

procedure TLowerBase.CheckSignature(ADecl: TMethodDecl; AIsCallee: Boolean);
var
  I, J, K: Int;
  P: TMethodParam;
begin
  if (ADecl.TypeParams <> nil) or (ADecl.OwnerTypeParams <> nil) then
    Unsupported('generic routine ' + ADecl.Name);
  { A routine written elsewhere is called like any other on this target,
    by the name it is bound to, when it takes and returns plain values: a
    record by value would travel as the C convention says, and a counted
    result would come with an ownership nobody stated. }
  if (ADecl.IsVarArgs and not ADecl.IsExternal) or (ADecl.IsExternal and not AIsCallee) then
    Unsupported('external routine ' + ADecl.Name);
  if ADecl.IsExternal then
  begin
    for I := 0 to ADecl.Params.Count - 1 do
    begin
      P := TMethodParam(ADecl.Params.Items[I]);
      if (P.ResolvedType = nil) or
         ((P.ResolvedType.Kind = tyRecord) and not (P.IsVarParam or P.IsOutParam)) then
        Unsupported('external routine ' + ADecl.Name);
    end;
    { a string comes back as from a routine of the program, with a reference
      that is the caller's: upstream stores it without taking another }
    if (ADecl.ResolvedReturnType <> nil) and IsManaged(ADecl.ResolvedReturnType) and
       (ADecl.ResolvedReturnType.Kind <> tyString) then
      Unsupported('external routine ' + ADecl.Name);
  end;
  { A routine declared inside this one is called with the addresses of the
    variables it uses ahead of its arguments (LowerCall).  One that makes
    closures has an environment as any routine does; one whose closures
    use Self, which it has only through its parent, stays upstream's. }
  if ((ADecl.EnclosingDecl <> nil) or ADecl.IsAnonThunk or
      ((ADecl.CapturedVars <> nil) and (ADecl.CapturedVars.Count > 0))) and
     { the body of a closure that shares nothing with the routine it is
       written in but Self: an ordinary routine whose first parameter is
       the environment }
     not ((not AIsCallee) and ADecl.IsAnonThunk and (ADecl.OwnerTypeName = '') and
          ((ADecl.CapturedVars = nil) or (ADecl.CapturedVars.Count = 0)) and
          EnvCovered(ADecl)) and
     { the body of a routine declared inside another: the places of the
       parent's variables are its first parameters (TLowering.Run) }
     not ((not AIsCallee) and (ADecl.EnclosingDecl <> nil) and (not ADecl.IsAnonThunk) and
          (ADecl.OwnerTypeName = '') and
          ((ADecl.EnvCaptured = nil) or (ADecl.EnvCaptured.IndexOf('Self') < 0))) and
     { a nested routine calling itself or one declared beside it }
     not (AIsCallee and (FDecl <> nil) and (FDecl.EnclosingDecl <> nil) and
          (not FDecl.IsAnonThunk) and (ADecl.EnclosingDecl = FDecl.EnclosingDecl) and
          (not ADecl.IsAnonThunk) and (ADecl.OwnerTypeName = '') and
          ((ADecl.EnvCaptured = nil) or (ADecl.EnvCaptured.IndexOf('Self') < 0))) and
     not (AIsCallee and (ADecl.EnclosingDecl = FDecl) and (FDecl <> nil) and
          (not FDecl.IsAnonThunk) and
          (not ADecl.IsAnonThunk) and (ADecl.OwnerTypeName = '') and
          ((ADecl.EnvCaptured = nil) or (ADecl.EnvCaptured.IndexOf('Self') < 0))) then
  begin
    if ADecl.IsAnonThunk and (EnvRefusal(ADecl) <> '') then
      Unsupported('closure with ' + EnvRefusal(ADecl));
    Unsupported('nested routine or closure ' + ADecl.Name);
  end;
  for I := 0 to ADecl.Params.Count - 1 do
  begin
    P := TMethodParam(ADecl.Params.Items[I]);
    if IsMethodPtr(P.ResolvedType) and not (P.IsVarParam or P.IsOutParam or P.IsOpenArray) then
    begin
      { its two words go by address, while there is a register for the
        address: past the sixth they travel on the stack themselves }
      if ADecl.Params.Count + 2 > 6 then
        Unsupported('method pointer parameter ' + P.ParamName + ' that may be passed on the stack');
      if (ADecl.CapturedVars <> nil) and (ADecl.CapturedVars.Count > 0) then
        Unsupported('method pointer parameter ' + P.ParamName + ' of a nested routine');
      Continue;
    end;
    if IsIntf(P.ResolvedType) then
    begin
      { its two words go in two registers, as upstream passes them; by
        value only, which is the form that keeps its own reference }
      if P.IsVarParam or P.IsOutParam or P.IsOpenArray then
        Unsupported('interface parameter ' + P.ParamName + ' that is not by value');
      { after the places of the parent's variables, which are arguments
        as any other; only while everything is in a register }
      if (ADecl.CapturedVars <> nil) and (ADecl.CapturedVars.Count > 0) and
         (ADecl.CapturedVars.Count + ADecl.Params.Count + 1 > 6) then
        Unsupported('interface parameter ' + P.ParamName + ' of a nested routine');
      { its two words are two arguments one after the other, in registers
        while there are any and then on the stack, as upstream passes
        them: the first may be the last in a register.  Not after a float
        or an open array, whose places are counted differently. }
      for K := 0 to I - 1 do
        if TMethodParam(ADecl.Params.Items[K]).IsOpenArray or
           (KindOf(TMethodParam(ADecl.Params.Items[K]).ResolvedType) in [vkFloat, vkF32]) then
          Unsupported('interface parameter ' + P.ParamName + ' after one that is not one word');
      Continue;
    end;
    if IsRefProc(P.ResolvedType) then
    begin
      { the address of the two words of a closure: the routine's own copy
        of them is made from it, or, by reference, they are the caller's }
      Continue;
    end;
    if P.IsOpenArray then
    begin
      { two words: where the elements start, and the last index.  The
        routine reads the caller's elements and never keeps them, const or
        not: upstream makes no copy of one passed by value. }
      { (out, with elements that hold nothing counted, is var: upstream
        clears nothing on either side) }
      if not (P.ResolvedType is TOpenArrayTypeDesc) or
         not OpenElemReached(TOpenArrayTypeDesc(P.ResolvedType).ElementType) or
         (P.IsOutParam and
          (IsManaged(TOpenArrayTypeDesc(P.ResolvedType).ElementType) or
           not (KindOf(TOpenArrayTypeDesc(P.ResolvedType).ElementType) in
             [vkInt, vkBool, vkPtr, vkFloat, vkF32]))) then
        Unsupported('open-array parameter ' + P.ParamName);
      { its two words are two integer arguments one after the other; a
        float beside them goes in its own registers }
      Continue;
    end;
    { an array of fixed size with nothing counted in it goes by its
      address whatever the mode; the routine called copies one it takes by
      value or const, as it does a record }
    if IsPlainStaticArray(P.ResolvedType) then
      Continue;
    if P.IsVarParam or P.IsOutParam then
      OwnedType(P.ResolvedType, 'var parameter ' + P.ParamName)
    else if P.IsConstParam or AIsCallee then
      { a const parameter is borrowed; a by-value one is the callee's to
        retain, so the caller of either passes the bare value }
      ValueType(P.ResolvedType, 'parameter ' + P.ParamName)
    else
      OwnedType(P.ResolvedType, 'parameter ' + P.ParamName);
  end;
  if IsIntf(ADecl.ResolvedReturnType) then
  begin
    { its two words are written through a pointer the caller passes first }
    if ADecl.IsExternal then
      Unsupported('result of interface type from external routine ' + ADecl.Name);
  end
  else if IsRefProc(ADecl.ResolvedReturnType) then
  begin
    { a closure comes back in the two result registers }
    if ADecl.IsExternal then
      Unsupported('result of closure type from external routine ' + ADecl.Name);
  end
  else if ADecl.ResolvedReturnType <> nil then
  begin
    if ADecl.ResolvedReturnType.Kind = tyRecord then
    begin
      if ADecl.IsExternal then
        Unsupported('result of record type from external routine ' + ADecl.Name);
      RecordResultBySret(ADecl.ResolvedReturnType);
    end
    else if IsPlainStaticArray(ADecl.ResolvedReturnType) then
    begin
      { written through a buffer of the caller's, as a record is; how a
        small one comes back has not been looked at }
      if ADecl.IsExternal or (ADecl.ResolvedReturnType.RawSize() <= 16) then
        Unsupported('result of type ' + ADecl.ResolvedReturnType.Name);
    end
    else
      OwnedType(ADecl.ResolvedReturnType, 'result');
  end;
end;

{ The element types of an open array the IR passes and reads: integers,
  booleans, characters, enumerations and strings. }
function TLowerBase.OpenElemCovered(AElem: TTypeDesc): Boolean;
begin
  Result := (AElem <> nil) and
    ((AElem.Kind = tyString) or (KindOf(AElem) in [vkInt, vkBool]));
end;

{ What the elements of an open array a routine receives, or passes on
  whole, may be: the routine reaches each one where the caller keeps it. }
function TLowerBase.OpenElemReached(AElem: TTypeDesc): Boolean;
begin
  Result := OpenElemCovered(AElem) or
    ((AElem <> nil) and ((KindOf(AElem) in [vkPtr, vkFloat, vkF32]) or (AElem.Kind = tyRecord) or
      IsRefProc(AElem)));
end;

{ The counted fields of a record, in the order upstream's backend walks
  them (EmitRecordFieldReleases): '' for a record that has none.  Only
  strings, objects and dynamic arrays that are fields of the record itself:
  a nested record or a fixed array with counted content, an interface, a
  closure or a weak field leaves the routine to upstream. }
function TLowerBase.RecordFields(AType: TTypeDesc): string;
begin
  Result := '';
  if (AType = nil) or (AType.Kind <> tyRecord) then
    Unsupported('fields of something that is not a record');
  AddRecordFields(AType, 0, Result);
end;

{ The counted fields of the record AType that starts ABase bytes into the
  one being described, added to AList.  A field that is itself a record
  gives its own where it stands, as upstream's walk does. }
procedure TLowerBase.AddRecordFields(AType: TTypeDesc; ABase: Int; var AList: string);
var
  I: Int;
  F: TFieldInfo;
  RT: TRecordTypeDesc;
begin
  RT := TRecordTypeDesc(AType);
  for I := 0 to RT.Fields.Count - 1 do
  begin
    F := TFieldInfo(RT.Fields.Items[I]);
    if F.TypeDesc = nil then
      Continue;
    if not ArcTypeHasManagedContent(F.TypeDesc) then
      Continue;
    if F.TypeDesc.Kind = tyRecord then
    begin
      if F.IsWeak or F.IsUnretained then
        Unsupported('record ' + AType.Name + ', whose field ' + F.Name +
          ' is counted in a way that is not handled');
      AddRecordFields(F.TypeDesc, ABase + F.Offset, AList);
      Continue;
    end;
    if ArcTypeIsRefClosure(F.TypeDesc) and (not F.IsWeak) and (not F.IsUnretained) and
       (((ABase + F.Offset) mod 8) = 0) then
    begin
      { a closure: its environment, the second word, counted as an object
        is.  As upstream's walk of the record has it. }
      if AList <> '' then
        AList := AList + ' ';
      AList := AList + MirArcKindName(akClass) + ' ' + IntToStr(ABase + F.Offset + 8);
      Continue;
    end;
    if (not IsManaged(F.TypeDesc)) or F.IsWeak or ArcTypeIsRefClosure(F.TypeDesc) then
      Unsupported('record ' + AType.Name + ', whose field ' + F.Name +
        ' is counted in a way that is not handled');
    if F.IsUnretained then
      Continue;
    if ((ABase + F.Offset) mod 8) <> 0 then
      Unsupported('record ' + AType.Name + ' with a counted field off a word boundary');
    if AList <> '' then
      AList := AList + ' ';
    AList := AList + MirArcKindName(ArcKindOf(F.TypeDesc)) + ' ' + IntToStr(ABase + F.Offset);
  end;
end;

{ One more reference to each counted field of the record at AAddr. }
procedure TLowerBase.RetainFields(const AFields: string; AAddr: Int);
var
  I, Ofs: Int;
  K: TMirArcKind;
begin
  for I := 0 to MirFieldCount(AFields) - 1 do
  begin
    MirFieldAt(AFields, I, K, Ofs);
    B.Retain(K, B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(AAddr, mtPtr),
      B.Imm(Ofs, mtPtr)), mtPtr)), mtPtr));
  end;
end;

{ The routine the runtime calls to retain and release the elements of a
  dynamic array of AElem: '' when they hold nothing counted, '?' when there
  is none to name. }
function TLowerBase.DynElemHook(AElem: TTypeDesc): string;
begin
  Result := '?';
  case ArcScopeExitReleaseKind(AElem) of
    arkNone:   Result := '';
    arkString: Result := '_DynElemsString';
    arkClass:  Result := '_DynElemsClass';
  end;
  if (Result = '?') and (ArcScopeExitReleaseKind(AElem) = arkAggregate) and (FEnv <> nil) then
  begin
    { elements with counted content: a routine made for their type; else
      the one upstream made for them }
    Result := FEnv.OwnElemHook(AElem);
    if Result = '' then
      Result := FEnv.ElemHook(FFunc.Name);
    if (Result = '') and (AElem.Kind = tyRecord) then
      { more than one in this routine: the one made for this shape }
      Result := FEnv.ElemHookFor(FFunc.Name,
        IntToStr(AElem.RawSize()) + ' ' + RecordFields(AElem));
    if Result = '' then
      Result := '?';
  end;
end;

{ One reference fewer.  The fields keep what they held: the caller clears
  or overwrites the record, or is leaving the frame. }
procedure TLowerBase.ReleaseFields(const AFields: string; AAddr: Int);
var
  I, Ofs: Int;
  K: TMirArcKind;
begin
  for I := 0 to MirFieldCount(AFields) - 1 do
  begin
    MirFieldAt(AFields, I, K, Ofs);
    B.Release(K, B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(AAddr, mtPtr),
      B.Imm(Ofs, mtPtr)), mtPtr)), mtPtr));
  end;
end;

{ A record about to be written over: what its counted fields hold is read
  now and released by ReleaseParked once the new bytes are in, so that code
  a release runs (a destructor) finds the new value in the record.  As
  upstream, which parks the old bytes in a buffer (EmitAggParkOld). }
procedure TLowerBase.ParkFields(const AFields: string; AAddr: Int);
var
  I, Ofs: Int;
  K: TMirArcKind;
begin
  SetLength(FParked, MirFieldCount(AFields));
  for I := 0 to MirFieldCount(AFields) - 1 do
  begin
    MirFieldAt(AFields, I, K, Ofs);
    FParked[I] := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(AAddr, mtPtr),
      B.Imm(Ofs, mtPtr)), mtPtr));
  end;
end;

procedure TLowerBase.ReleaseParked(const AFields: string);
var
  I, Ofs: Int;
  K: TMirArcKind;
begin
  for I := 0 to MirFieldCount(AFields) - 1 do
  begin
    MirFieldAt(AFields, I, K, Ofs);
    B.Release(K, B.R(FParked[I], mtPtr));
  end;
end;

{ A block of the frame for a record with counted fields that a call
  returns and an expression uses.  The frame owns what the block holds: the
  unwind table lists its fields, the statement that used it gives them up
  when it ends, and the routine does on its way out for a statement that
  jumped away.  Gives the register with the block's address. }
function TLowerBase.NewRecordTemp(AType: TTypeDesc): Int;
var
  Slot, Fields, Entry: string;
  Size: Int;
begin
  Fields := RecordFields(AType);
  Size := ((AType.RawSize() + 7) div 8) * 8;
  Inc(FRecTemps);
  Slot := 'rt' + IntToStr(FRecTemps);
  B.AddRecordSlot(Slot, Size, Fields, FFrontSlots);
  Inc(FFrontSlots);
  Entry := Slot + '|' + IntToStr(Size) + '|' + Fields;
  FRecLive.Add(Entry);
  FRecAll.Add(Entry);
  FRecLog.Add(Entry);
  Result := B.SlotAddr(Slot);
end;

{ Gives up what a block holds and clears it. }
procedure TLowerBase.DropRecordTemp(const AEntry: string);
var
  P, Q, Addr: Int;
  Rest: string;
begin
  P := Pos('|', AEntry);
  Rest := Copy(AEntry, P + 1, Length(AEntry));
  Q := Pos('|', Rest);
  Addr := B.SlotAddr(Copy(AEntry, 0, P));
  ReleaseFields(Copy(Rest, Q + 1, Length(Rest)), Addr);
  B.Call('memset', mtVoid, [B.R(Addr, mtPtr), B.Imm(0, mtI64),
    B.Imm(StrToInt(Copy(Rest, 0, Q)), mtI64)]);
end;

{ The end of a statement: the blocks it filled since AMark.  After a jump
  away nothing can be added here; the routine's way out sees to them. }
procedure TLowerBase.FlushRecordTemps(AMark: Int);
var
  I: Int;
begin
  if FOpen then
    for I := AMark to FRecLive.Count - 1 do
      DropRecordTemp(FRecLive.Strings[I]);
  while FRecLive.Count > AMark do
    FRecLive.Delete(FRecLive.Count - 1);
end;

{ How a record comes back, as upstream's backend has it: through a buffer
  whose address the caller passes ahead of every other argument (True), or
  as the eight bytes of the record in the result register (False).  Only a
  record with nothing counted in it; the two-register and floating-point
  classes are not handled. }
function TLowerBase.RecordResultBySret(AType: TTypeDesc): Boolean;
var
  C: TRecReturnClass;
begin
  Result := True;
  { with counted fields it comes through the caller's buffer, always }
  if not IsPlainRecord(AType) then
    RecordFields(AType);
  C := RecretClassify(TRecordTypeDesc(AType));
  if C = rcSret then
    Exit(True);
  if (C = rcInt1) and (AType.RawSize() in [1, 2, 4, 8]) then
    Exit(False);
  if (C = rcSSE1) and (AType.RawSize() in [4, 8]) then
    Exit(False);
  { two words in two registers.  Upstream moves sixteen bytes whatever the
    record's size, so only one that fills them }
  if (C in [rcInt2, rcSSE2, rcIntSSE, rcSSEInt]) and (AType.RawSize() = 16) then
    Exit(False);
  Unsupported('result of record type ' + AType.Name + ', returned in registers');
end;

{ What a record that comes back in registers is there, as upstream has it
  (EmitRecordReturnEpilogue): ALo the first word as it lies in memory, an
  integer of 1, 2, 4 or 8 bytes in %rax or a float of 4 or 8 in %xmm0; AHi
  the second word, an integer or a float in the next register of its class,
  or mtVoid when the record is one word. }
procedure TLowerBase.RecordResultWords(AType: TTypeDesc; out ALo, AHi: TMirType);
begin
  ALo := mtI64;
  AHi := mtVoid;
  case RecretClassify(TRecordTypeDesc(AType)) of
    rcInt1:
      case AType.RawSize() of
        1: ALo := mtI8;
        2: ALo := mtI16;
        4: ALo := mtI32;
      end;
    rcSSE1:
      if AType.RawSize() = 4 then
        ALo := mtF32
      else
        ALo := mtF64;
    rcInt2:
      AHi := mtI64;
    rcSSE2:
      begin
        ALo := mtF64;
        AHi := mtF64;
      end;
    rcIntSSE:
      AHi := mtF64;
    rcSSEInt:
      begin
        ALo := mtF64;
        AHi := mtI64;
      end;
  end;
end;

{ The words of the record at APlace, as a routine returns them: the first
  is the result (an integer narrower than a word widened with zeros), AHi
  the second or nil. }
function TLowerBase.LoadRecordResult(AType: TTypeDesc; APlace: Int; out AHi: TMirOperand): TMirOperand;
var
  Lo, Hi: TMirType;
  V: Int;
begin
  RecordResultWords(AType, Lo, Hi);
  AHi := nil;
  V := B.Load(Lo, B.R(APlace, mtPtr));
  if Lo in [mtI8, mtI16, mtI32] then
    Result := B.R(B.Convert(moZExt, mtI64, B.R(V, Lo)), mtI64)
  else
    Result := B.R(V, Lo);
  if Hi <> mtVoid then
    AHi := B.R(B.Load(Hi, B.R(B.Binary(moAdd, mtPtr, B.R(APlace, mtPtr), B.Imm(8, mtPtr)),
      mtPtr)), Hi);
end;

{ The record a call has just returned in registers, written at APlace: ALo
  is the call's result.  Nothing may come between the call and this. }
procedure TLowerBase.StoreRecordResult(AType: TTypeDesc; APlace, ALo: Int);
var
  Lo, Hi: TMirType;
  H: Int;
begin
  RecordResultWords(AType, Lo, Hi);
  H := -1;
  if Hi <> mtVoid then
    H := B.CallHi(Hi);
  if Lo in [mtI8, mtI16, mtI32] then
    B.Store(Lo, B.R(B.Convert(moTrunc, Lo, B.R(ALo, mtI64)), Lo), B.R(APlace, mtPtr))
  else
    B.Store(Lo, B.R(ALo, Lo), B.R(APlace, mtPtr));
  if Hi <> mtVoid then
    B.Store(Hi, B.R(H, Hi),
      B.R(B.Binary(moAdd, mtPtr, B.R(APlace, mtPtr), B.Imm(8, mtPtr)), mtPtr));
end;

{ The type of the value such a call yields. }
function RecordResultType(ALo: TMirType): TMirType;
begin
  if ALo in [mtI8, mtI16, mtI32] then
    Result := mtI64
  else
    Result := ALo;
end;

function TLowerBase.NewLabel(const ABase: string): string;
begin
  Inc(FLabels);
  Result := ABase + IntToStr(FLabels);
end;

procedure TLowerBase.StartBlock(const AName: string);
begin
  B.StartBlock(AName);
  FOpen := True;
end;

{ Code after Exit, Break or Continue is unreachable but must still be
  lowered into a well-formed block. }
procedure TLowerBase.Jump(const ATarget: string);
begin
  if not FOpen then
    StartBlock(NewLabel('dead'));
  B.Br(ATarget);
  FOpen := False;
end;

procedure TLowerBase.Branch(ACond: TMirOperand; const AThen, AElse: string);
begin
  B.CondBr(ACond, AThen, AElse);
  FOpen := False;
end;

function TLowerBase.AddVar(const AName: string; AReg: Int; ADesc: TTypeDesc;
  AByRef: Boolean): TLocal;
begin
  Result := TLocal.Create();
  Result.Name := AName;
  Result.Reg := AReg;
  Result.Desc := ADesc;
  Result.ByRef := AByRef;
  FVarNames.Add(LowerCase(AName));
  FVars.Add(Result);
end;

function TLowerBase.FindVar(const AName: string): TLocal;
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
function TLowerBase.Narrow(AValue: TMirOperand; AType: TTypeDesc): TMirOperand;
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

function TLowerBase.Low32(AValue: TMirOperand): TMirOperand;
begin
  if AValue.IsReg then
    Result := B.R(B.Convert(moTrunc, mtI32, AValue), mtI32)
  else
    Result := B.Imm(WrapConst(AValue.Value, 4, False), mtI32);
end;

function TLowerBase.Dup(AValue: TMirOperand): TMirOperand;
begin
  if AValue.IsReg then
    Result := B.R(AValue.Reg, AValue.Typ)
  else
    Result := B.Imm(AValue.Value, AValue.Typ);
end;

function TLowerBase.AddrOf(AVar: TLocal): TMirOperand;
begin
  if AVar.Weak then
    Unsupported('address of a weak variable');
  if AVar.Slot <> '' then
    Result := B.R(B.SlotAddr(AVar.Slot), mtPtr)
  else
    Result := B.R(AVar.Reg, mtPtr);
end;

function TLowerBase.SlotValue(const ASlot: string): TMirOperand;
begin
  Result := B.R(B.Load(mtPtr, B.R(B.SlotAddr(ASlot), mtPtr)), mtPtr);
end;

{ Stores a reference where the frame, or a caller's variable, owns one: the
  new value is retained unless the routine already owns it (nil needs
  nothing) and stored, and only then is the value stored before released:
  code the release runs finds the new value in the place.  As upstream
  (EmitArcSwapOp, EmitArcClearOp). }
procedure TLowerBase.StoreManaged(AAddr: TMirOperand; AKind: TMirArcKind;
  AValue: TMirOperand; AOwned: Boolean);
var
  Old: Int;
begin
  if AValue.IsReg and (not AOwned) then
    B.Retain(AKind, Dup(AValue));
  Old := B.Load(mtPtr, Dup(AAddr));
  B.Store(mtPtr, AValue, AAddr);
  B.Release(AKind, B.R(Old, mtPtr));
end;

{ The value of type AType stored at AAddr, extended as a variable of that
  type is. }
function TLowerBase.LoadAt(AAddr: TMirOperand; AType: TTypeDesc; const AWhat: string): TMirOperand;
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
procedure TLowerBase.StoreAt(AAddr: TMirOperand; AType: TTypeDesc; AValue: TMirOperand;
  AOwned, AUnretained: Boolean; const AWhat: string);
var
  Want, Stored: TMirType;
begin
  if IsBigSet(AType) then
  begin
    { a set of more than 64 members: its bytes }
    if AValue.Typ <> mtPtr then
      Unsupported(AWhat + ' of a set from something that is not one');
    B.Call('memcpy', mtVoid, [AAddr, AValue, B.Imm(AType.RawSize(), mtI64)]);
    Exit;
  end;
  Want := ValueType(AType, AWhat);
  if AValue.Typ <> Want then
    Unsupported(AWhat + ' with a conversion from ' + MirTypeName(AValue.Typ) +
      ' to ' + MirTypeName(Want));
  if (AType.Kind = tyRecord) and not IsPlainRecord(AType) then
  begin
    { upstream's order: a reference more to what the source holds, the
      bytes, then one fewer to what the destination held.  Both addresses
      are used more than once. }
    if (not AValue.IsReg) or (not AAddr.IsReg) then
      Unsupported(AWhat + ' of a whole record at a constant address');
    RetainFields(RecordFields(AType), AValue.Reg);
    ParkFields(RecordFields(AType), AAddr.Reg);
    B.Call('memcpy', mtVoid, [AAddr, AValue, B.Imm(AType.RawSize(), mtI64)]);
    ReleaseParked(RecordFields(AType));
    Exit;
  end;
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

function TLowerBase.ReadVar(AVar: TLocal): TMirOperand;
begin
  if AVar.Weak then
  begin
    { a [Weak] variable is read through the runtime, which gives the
      object with a reference of the statement's, or nil (upstream's
      atomic weak read) }
    if (AVar.Desc = nil) or (AVar.Desc.Kind <> tyClass) or (not AVar.ByRef) then
      Unsupported('[Weak] variable of a kind not covered');
    Result := B.R(B.Call('_WeakLoad', mtPtr, [B.R(AVar.Reg, mtPtr)]), mtPtr);
    HoldKindForStatement(Dup(Result), akClass);
    Exit;
  end;
  if AVar.Slot <> '' then
    Result := SlotValue(AVar.Slot)
  else if AVar.ByRef then
    Result := LoadAt(B.R(AVar.Reg, mtPtr), AVar.Desc, 'variable')
  else
    Result := B.R(AVar.Reg, ValueType(AVar.Desc, 'variable'));
end;

procedure TLowerBase.WriteVar(AVar: TLocal; AValue: TMirOperand; AOwned: Boolean;
  const AWhat: string);
var
  Want: TMirType;
begin
  if AVar.IsConst then
    Unsupported(AWhat + ' to a const parameter');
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
function TLowerBase.NewTemp(AValue: TMirOperand; AType: TTypeDesc): string;
begin
  if not IsManaged(AType) then
    Unsupported('owned value that is not a class reference or a string');
  Result := NewTempKind(AValue, ArcKindOf(AType));
end;

function TLowerBase.NewTempKind(AValue: TMirOperand; AKind: TMirArcKind): string;
var
  Free: TStringList;
begin
  { one nothing holds any more, of the same kind (the unwind table records
    the kind of each slot), or a new one.  A free slot holds nil. }
  if AKind = akString then
    Free := FFreeStr
  else
    Free := FFreeCls;
  if (AKind in [akString, akClass]) and (Free.Count > 0) then
  begin
    Result := Free.Strings[Free.Count - 1];
    Free.Delete(Free.Count - 1);
  end
  else
  begin
    Result := 'tmp' + IntToStr(FTemps + 1);
    B.AddManagedSlot(Result, AKind, FFrontSlots);
    Inc(FFrontSlots);
    SetLength(FTempKinds, FTemps + 1);
    FTempKinds[FTemps] := AKind;
    Inc(FTemps);
  end;
  FTmpLog.Add(Result);
  SetLength(FTmpLogKinds, FTmpLog.Count);
  FTmpLogKinds[FTmpLog.Count - 1] := AKind;
  B.Store(mtPtr, Dup(AValue), B.R(B.SlotAddr(Result), mtPtr));
end;

{ The slot is emptied before the release, so that a destructor that raises
  does not have the unwinder release the value again.  A slot never filled
  on this path holds nil, whose release does nothing. }
procedure TLowerBase.ReleaseTemp(const ASlot: string; AKind: TMirArcKind);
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
procedure TLowerBase.HoldKind(AValue: TMirOperand; AKind: TMirArcKind);
begin
  FHeld.Add(NewTempKind(AValue, AKind));
  SetLength(FHeldKinds, FHeld.Count);
  FHeldKinds[FHeld.Count - 1] := AKind;
end;

procedure TLowerBase.HoldTemp(AValue: TMirOperand; AType: TTypeDesc);
begin
  FHeld.Add(NewTemp(AValue, AType));
  SetLength(FHeldKinds, FHeld.Count);
  FHeldKinds[FHeld.Count - 1] := ArcKindOf(AType);
end;

{ The temporary's holder is done with it and has released it: the slot can
  hold the next value of its kind. }
procedure TLowerBase.GiveBack(const ASlot: string; AKind: TMirArcKind);
begin
  if AKind = akString then
  begin
    if FFreeStr.IndexOf(ASlot) < 0 then
      FFreeStr.Add(ASlot);
  end
  else if (AKind = akClass) and (FFreeCls.IndexOf(ASlot) < 0) then
    { a slot of another kind is not used again: the unwind table records
      one kind for each }
    FFreeCls.Add(ASlot);
end;

procedure TLowerBase.DropTemps(AMark: Int);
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
{ Whether a string lent to a parameter (const or by value) is given a
  reference of its own for the call: upstream's ConstStrShape, for a value
  nobody owns.  A literal and a constant last for ever; a plain variable of
  the routine keeps its own reference through the call, unless the routine
  called can reach it (APinPlain: it also takes a string by reference, or
  its parameters are not known); anything else can be changed under the
  call -- a module-level variable, a field, what a var parameter names, a
  variable whose address is taken or that a nested routine shares. }
function TLowerBase.PinsStringArg(AExpr: TASTExpr; APinPlain: Boolean): Boolean;
var
  IE: TIdentExpr;
begin
  Result := True;
  if AExpr is TStringLiteral then
    Exit(False);
  if AExpr is TIdentExpr then
  begin
    IE := TIdentExpr(AExpr);
    if IE.IsImplicitSelfMethod or IE.IsConstant then
      Exit(False);
    if (not IE.IsGlobal) and (IE.ParamMode = pmNone) and (IE.ImplicitFieldInfo = nil) and
       (FPinUnsafe.IndexOf(IE.Name) < 0) and
       not (((FDecl.CapturedVars <> nil) and (FDecl.CapturedVars.IndexOf(IE.Name) >= 0)) or
            ((FDecl.EnvCaptured <> nil) and (FDecl.EnvCaptured.IndexOf(IE.Name) >= 0)) or
            ((FDecl.BlockEnvCaptured <> nil) and (FDecl.BlockEnvCaptured.IndexOf(IE.Name) >= 0))) then
      Exit(APinPlain);
  end;
end;

{ Whether the routine keeps the object a name stands for alive by itself,
  so that a method called on it cannot drop its last reference: Self,
  Result, a variable of the routine that owns its reference, a parameter
  taken by value.  Upstream's RecvNameIsHeld. }
function TLowerBase.RecvNameHeld(const AName: string): Boolean;
var
  I: Int;
  VD: TVarDecl;
  P: TMethodParam;
begin
  Result := False;
  { the variable a for-in loop keeps its enumerator in is the loop's own }
  if Pos('__forin_', AName) = 0 then
    Exit(True);
  if ((FDecl.CapturedVars <> nil) and (FDecl.CapturedVars.IndexOf(AName) >= 0)) or
     ((FDecl.EnvCaptured <> nil) and (FDecl.EnvCaptured.IndexOf(AName) >= 0)) or
     ((FDecl.BlockEnvCaptured <> nil) and (FDecl.BlockEnvCaptured.IndexOf(AName) >= 0)) then
    Exit;
  if SameText(AName, 'Self') then
    Exit(FSelfReg >= 0);
  if FindVar(AName) = nil then
    Exit;
  if SameText(AName, 'Result') then
    Exit(True);
  if FDecl.Body <> nil then
    for I := 0 to FDecl.Body.Decls.Count - 1 do
    begin
      VD := TVarDecl(FDecl.Body.Decls.Items[I]);
      if VD.Names.IndexOf(AName) >= 0 then
        Exit((not VD.IsWeak) and not VD.IsUnretained);
    end;
  for I := 0 to FDecl.Params.Count - 1 do
  begin
    P := TMethodParam(FDecl.Params.Items[I]);
    if SameText(P.ParamName, AName) then
      Exit(not (P.IsVarParam or P.IsOpenArray or P.IsConstParam));
  end;
end;

{ The receiver of a method call, in the forms LowerReceiver takes: whether
  the routine already keeps it alive.  A field of Self, a module-level
  variable, an element, what a var or const parameter names are not, and
  get a reference until the statement ends.  Upstream's CallRecvHolds. }
function TLowerBase.RecvHeld(const AName: string; AExpr: TASTExpr;
  AImplicitBase: TFieldInfo): Boolean;
var
  IE: TIdentExpr;
begin
  if AImplicitBase <> nil then
    Exit(False);
  if AExpr <> nil then
  begin
    if not (AExpr is TIdentExpr) then
      Exit(False);
    IE := TIdentExpr(AExpr);
    if IE.IsGlobal or IE.IsThreadVar or IE.IsImplicitSelf or IE.IsImplicitSelfMethod or
       IE.IsMetaclassRef or IE.IsConstant or (IE.LoweredExpr <> nil) then
      Exit(False);
    if IE.ParamMode = pmVar then
      Exit(False);
    Exit(RecvNameHeld(IE.Name));
  end;
  if AName = '' then
    Exit(True);
  Result := RecvNameHeld(AName);
end;

procedure TLowerBase.HoldForStatement(AValue: TMirOperand; AType: TTypeDesc);
begin
  HoldKindForStatement(AValue, ArcKindOf(AType));
end;

{ A temporary that lives until the statement ends.  It is kept in a slot
  the unwind table lists, so that a fault in the statement gives it back. }
procedure TLowerBase.HoldKindForStatement(AValue: TMirOperand; AKind: TMirArcKind);
begin
  FStmtHeld.Add(NewTempKind(AValue, AKind));
  SetLength(FStmtKinds, FStmtHeld.Count);
  FStmtKinds[FStmtHeld.Count - 1] := AKind;
end;

{ Releases the receivers held, the latest first. }
procedure TLowerBase.EndFullExpression;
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

function TLowerBase.SelfValue: TMirOperand;
begin
  if FSelfReg < 0 then
    Unsupported('Self outside a method');
  { a closure's [Weak Self] was read once on the way in (_WeakLoad) and is
    held for the call: the object cannot go while the closure runs }
  Result := B.R(FSelfReg, mtPtr);
end;

function TLowerBase.FieldAddr(ABase: TMirOperand; AField: TFieldInfo): TMirOperand;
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
{ The address of a thread variable, in the thread that runs. }
function TLowerBase.ThreadAddr(const AName: string): TMirOperand;
var
  Lbl, Node: string;
begin
  Lbl := '';
  if FEnv <> nil then
    Lbl := FEnv.ThreadLabel(AName, FFunc.Name);
  if Lbl = '' then
    Unsupported('thread variable ' + AName + ' whose label is not certain');
  { one that holds a counted value has a node, which the routine arms on
    entry so that the thread gives the value back when it ends }
  Node := Lbl;
  { an interface's two words have labels of their own, and one node }
  if Copy(Node, Length(Node) - 4, 4) = '_obj' then
    Node := Copy(Node, 0, Length(Node) - 4)
  else if Copy(Node, Length(Node) - 5, 5) = '_itab' then
    Node := Copy(Node, 0, Length(Node) - 5);
  if not FEnv.HasSymbol('_tvn_' + Node) then
    Node := Lbl;
  if FEnv.HasSymbol('_tvn_' + Node) and not B.ArmNode('_tvn_' + Node) then
    Unsupported('thread variable ' + AName + ' that is to be armed');
  Result := B.R(B.TlsAddr(Lbl), mtPtr);
end;

function TLowerBase.GlobalAddr(const AName: string): TMirOperand;
var
  Lbl: string;
begin
  Lbl := '';
  { a [Weak] one holds a box of the runtime's, read and written only
    through the runtime: left to upstream }
  if (FEnv <> nil) and FEnv.WeakGlobal(AName) then
    Unsupported('[Weak] module-level variable ' + AName);
  if FEnv <> nil then
    Lbl := FEnv.GlobalLabel(AName, FFunc.Name);
  { a thread variable reached as a receiver comes here too }
  if (Lbl = '') and (FEnv <> nil) and (FEnv.ThreadLabel(AName, FFunc.Name) <> '') then
    Exit(ThreadAddr(AName));
  if Lbl = '' then
    Unsupported('global variable ' + AName + ' whose label is not certain');
  Result := B.R(B.SymAddr(Lbl), mtPtr);
end;

function TLowerBase.SectionGlobal(const AName: string): Boolean;
var
  I: Int;
  Known: Boolean;
begin
  Result := False;
  if (FSection = nil) or (FEnv = nil) or (AName = '') or (FindVar(AName) <> nil) then
    Exit;
  Known := Copy(AName, 0, 7) = '__excv_';
  for I := 0 to FSection.HandlerNames.Count - 1 do
    if FSection.HandlerNames.Strings[I] = AName then
      Known := True;
  Result := Known and (FEnv.GlobalLabel(AName, FFunc.Name) <> '');
end;

{ Whether a receiver of type AType (nil for Self) is something a field can
  be offset from: an object when the access is a class access, else a plain
  record. }
function TLowerBase.PlaceHolds(AType: TTypeDesc; AIsClassAccess: Boolean): Boolean;
begin
  if (AType = nil) or (AType.Kind = tyClass) then
    Result := AIsClassAccess
  else
    Result := (not AIsClassAccess) and (AType.Kind = tyRecord);
end;

{ The runtime's string routines return a string nobody owns yet.  Taking
  the first reference at once makes it a value this routine owns, like a
  call's result: stored it is handed over, used it is released. }
function TLowerBase.FreshString(AReg: Int): TMirOperand;
begin
  B.Retain(akString, B.R(AReg, mtPtr));
  Result := B.R(AReg, mtPtr);
end;

{ A string the runtime made and upstream never gives back was never counted
  in upstream's code, so its leak tracker never saw it; here FreshString
  counted it, and the tracker took note.  Where such a string is lost as
  upstream loses it, a build that tracks leaks takes it out of the tracker,
  so that the report names what upstream's report names.  To be called right
  after the LowerExpr that returned AOp. }
procedure TLowerBase.LoseFresh(const AOp: TMirOperand);
begin
  if (FEnv <> nil) and FEnv.TrackLeaks and FOwned and FFresh and AOp.IsReg and
     (AOp.Typ = mtPtr) then
    B.Call('_LeakTrackString', mtVoid, [AOp, B.Imm(0, mtI64)]);
end;

constructor TMirSection.Create();
begin
  inherited Create();
  HandlerGlobals := TStringList.Create();
  HandlerNames := TStringList.Create();
end;

destructor TMirSection.Destroy;
begin
  HandlerGlobals.Free();
  HandlerNames.Free();
  inherited Destroy();
end;

procedure TMirSection.Before(B: TMirBuilder);
begin
end;

procedure TMirSection.After(B: TMirBuilder);
begin
end;

function TMirEnv.StringLabel(const AValue: string): string;
begin
  Result := '';
end;

function TMirEnv.GlobalLabel(const AName, ARoutine: string): string;
begin
  Result := '';
end;

function TMirEnv.ElemHookFor(const ARoutine, AShape: string): string;
begin
  Result := '';
end;

function TMirEnv.ItabHook(const ARoutine: string): string;
begin
  Result := '';
end;

function TMirEnv.ItabFor(AClass, AIntf: TTypeDesc; const ARoutine: string): string;
begin
  Result := Self.ItabHook(ARoutine);
end;

function TMirEnv.OwnElemHook(AElem: TTypeDesc): string;
begin
  Result := '';
end;

function TMirEnv.ElemHook(const ARoutine: string): string;
begin
  Result := '';
end;

function TMirEnv.ThreadLabel(const AName, ARoutine: string): string;
begin
  Result := '';
end;

function TMirEnv.HasSymbol(const AName: string): Boolean;
begin
  Result := False;
end;

function TMirEnv.WeakGlobal(const AName: string): Boolean;
begin
  Result := False;
end;

end.
