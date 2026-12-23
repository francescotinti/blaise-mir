{ Routines no declaration stands for: the ones a backend makes up from the
  shape of a type.  Built straight in the IR, to do what upstream's do. }
unit mir.synth;

interface

uses
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen, blaise.codegen.arcshapes,
  mir.types, mir.instr, mir.build, mir.lower.base;

type
  { One thing a section does before or after its statements. }
  TSectionOpKind = (sokCall,      { Sym() }
                    sokCallArgs,  { Sym(main's two parameters) }
                    sokCallSyms,  { Sym(the address of A [, of B]) }
                    sokRelease,   { the word at A + Off is given up }
                    sokWeakClear, { _WeakClear(the address of A) }
                    sokAggregate, { what the value of type Ty at A holds is given up }
                    sokZero);     { the word, or the byte, at A + Off is zero }

  TSectionOp = class
  public
    Kind: TSectionOpKind;
    Sym, A, B: string;
    Off: Int;
    Wide: Boolean;       { sokZero: a word, not a byte }
    Arc: TMirArcKind;
    Ty: TTypeDesc;
  end;

  { A section whose before and after are lists of such things. }
  TSectionPlan = class(TMirSection)
  public
    Pre, Post: TObjectList;
    constructor Create(const AName: string; AIsMain: Boolean);
    destructor Destroy; override;
    procedure Before(B: TMirBuilder); override;
    procedure After(B: TMirBuilder); override;
    procedure Run(B: TMirBuilder; AOps: TObjectList);
    procedure AddCall(AOps: TObjectList; const ASym: string);
    procedure AddCallArgs(AOps: TObjectList; const ASym: string);
    procedure AddCallSyms(AOps: TObjectList; const ASym, AA, AB: string);
    { What the program's end does to a module-level variable of AType at
      ALabel (upstream's EmitGlobalReleaseOne).  An interface's label is its
      object word's. }
    procedure AddGlobalRelease(AOps: TObjectList; const ALabel: string; AType: TTypeDesc;
      AWeak: Boolean);
    { The ASize bytes at ALabel are zero: word by word, then byte by byte. }
    procedure AddZero(AOps: TObjectList; const ALabel: string; ASize: Int);
    { A module-level variable that holds an object, at ALabel. }
    procedure AddClassRelease(AOps: TObjectList; const ALabel: string);
    { The targets of the releases in AOps, in order: for checking against
      upstream's. }
    function ReleaseLabels(AOps: TObjectList): string;
  end;

{ A routine that is all section and no statements. }
function SynthPlain(APlan: TSectionPlan): TMirFunction;

{ The routine the runtime calls with the elements of an array it resizes or
  copies, when they hold counted values: ACount elements of AElem from
  AData on take a reference each (AMode <> 0) or give theirs up (upstream's
  EmitDynElemHooks). }
function SynthElemHook(const ASymbol: string; AElem: TTypeDesc): TMirFunction;

{ What a thread does as it ends with its copy of a thread variable of AType
  at ALabel (an interface's: its object word's): the copy is nil first,
  then what it held is given up (upstream's EmitThreadVarFini). }
function SynthThreadFini(const ASymbol, ALabel: string; AType: TTypeDesc;
  AWeak, AUnretained: Boolean): TMirFunction;

{ The routine the runtime calls when the last reference to an instance of
  AType goes: the destructor the class has, nearest first, then every
  counted field gives up what it holds and is nil.  Also for the record of
  variables a routine shares with its closures, which has no destructor.
  ADestroy: the destructor's symbol, '' for none. }
function SynthFieldCleanup(const ASymbol: string; AType: TRecordTypeDesc;
  const ADestroy: string): TMirFunction;

{ The symbol of the destructor the cleanup of AType calls: the class's own
  or the nearest ancestor's; '' when none declares one. }
function CleanupDestroySymbol(AType: TRecordTypeDesc): string;

implementation

type
  TCleanupWalk = class
  public
    B: TMirBuilder;
    Base: Int;
    NoZero: Boolean;     { the word keeps what it held, released }
    Retain: Boolean;     { the walk takes references, where it would give them up }
    function Place(AOffset: Int): Int;
    procedure ReleaseAt(AOffset: Int; AKind: TMirArcKind);
    procedure WalkRecord(AType: TRecordTypeDesc; AOffset: Int);
    procedure WalkManaged(AType: TTypeDesc; AOffset: Int);
    procedure WalkArray(AType: TStaticArrayTypeDesc; AOffset: Int);
  end;

function ScalarKind(AType: TTypeDesc; out AKind: TMirArcKind): Boolean;
begin
  Result := True;
  AKind := akClass;
  if AType.IsString() then
    AKind := akString
  else if AType.Kind = tyDynArray then
    AKind := akDynArray
  else if not (AType.Kind in [tyClass, tyInterface]) then
    Result := False;
end;

function TCleanupWalk.Place(AOffset: Int): Int;
begin
  if AOffset = 0 then
    Result := Base
  else
    Result := B.Binary(moAdd, mtPtr, B.R(Base, mtPtr), B.Imm(AOffset, mtPtr));
end;

{ what the word holds is given up, the word made nil first }
procedure TCleanupWalk.ReleaseAt(AOffset: Int; AKind: TMirArcKind);
var
  A, V: Int;
begin
  A := Place(AOffset);
  if Retain then
  begin
    B.Retain(AKind, B.R(B.Load(mtPtr, B.R(A, mtPtr)), mtPtr));
    Exit;
  end;
  if NoZero then
  begin
    B.Release(AKind, B.R(B.Load(mtPtr, B.R(A, mtPtr)), mtPtr));
    Exit;
  end;
  { the word is nil before what it held is given up: code the release runs
    finds it so (upstream's EmitReleaseSlotAt, since f2f1ffc4 in every walk
    that clears) }
  V := B.Load(mtPtr, B.R(A, mtPtr));
  B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A, mtPtr));
  B.Release(AKind, B.R(V, mtPtr));
end;

{ upstream's walk (EmitRecordFieldReleases): the fields in order, a record
  among them walked where it stands, an array element by element }
procedure TCleanupWalk.WalkRecord(AType: TRecordTypeDesc; AOffset: Int);
var
  I: Int;
  F: TFieldInfo;
  K: TMirArcKind;
begin
  if AType = nil then
    Exit;
  for I := 0 to AType.Fields.Count - 1 do
  begin
    F := TFieldInfo(AType.Fields.Items[I]);
    if F.TypeDesc = nil then
      Continue;
    if F.TypeDesc.Kind = tyRecord then
    begin
      WalkRecord(TRecordTypeDesc(F.TypeDesc), AOffset + F.Offset);
      Continue;
    end;
    if ArcTypeIsRefClosure(F.TypeDesc) then
    begin
      { a closure: its environment, the second word }
      ReleaseAt(AOffset + F.Offset + 8, akClass);
      Continue;
    end;
    if F.TypeDesc.Kind = tyStaticArray then
    begin
      if ArcTypeHasManagedContent(F.TypeDesc) then
        WalkArray(TStaticArrayTypeDesc(F.TypeDesc), AOffset + F.Offset);
      Continue;
    end;
    if not ScalarKind(F.TypeDesc, K) then
      Continue;
    if F.IsUnretained then
      Continue;
    if F.IsWeak then
    begin
      { a weak field's word is a counted reference to a box of the
        runtime's: a copy shares it, a word about to be written over gives
        it up, and a place that ends is cleared (upstream's
        EmitWeakRetainAt, EmitWeakReleaseAt) }
      if Retain then
        B.Call('_WeakAddRef', mtVoid,
          [B.R(B.Load(mtPtr, B.R(Place(AOffset + F.Offset), mtPtr)), mtPtr)])
      else if NoZero then
        B.Call('_WeakRelease', mtVoid,
          [B.R(B.Load(mtPtr, B.R(Place(AOffset + F.Offset), mtPtr)), mtPtr)])
      else
        B.Call('_WeakClear', mtVoid, [B.R(Place(AOffset + F.Offset), mtPtr)]);
      Continue;
    end;
    { an interface: the object, its first word }
    ReleaseAt(AOffset + F.Offset, K);
  end;
end;

procedure TCleanupWalk.WalkManaged(AType: TTypeDesc; AOffset: Int);
var
  K: TMirArcKind;
begin
  if AType = nil then
    Exit;
  if AType.Kind = tyRecord then
    WalkRecord(TRecordTypeDesc(AType), AOffset)
  else if AType.Kind = tyStaticArray then
    WalkArray(TStaticArrayTypeDesc(AType), AOffset)
  else if ArcTypeIsRefClosure(AType) then
    ReleaseAt(AOffset + 8, akClass)
  else if ScalarKind(AType, K) then
    ReleaseAt(AOffset, K);
end;

procedure TCleanupWalk.WalkArray(AType: TStaticArrayTypeDesc; AOffset: Int);
var
  I, Size: Int;
begin
  if (AType = nil) or (AType.ElementType = nil) then
    Exit;
  Size := AType.ElementType.RawSize();
  for I := 0 to AType.HighBound - AType.LowBound do
    WalkManaged(AType.ElementType, AOffset + I * Size);
end;

constructor TSectionPlan.Create(const AName: string; AIsMain: Boolean);
begin
  inherited Create();
  Name := AName;
  IsMain := AIsMain;
  Pre := TObjectList.Create(True);
  Post := TObjectList.Create(True);
end;

destructor TSectionPlan.Destroy;
begin
  Pre.Free();
  Post.Free();
  inherited Destroy();
end;

procedure TSectionPlan.AddCall(AOps: TObjectList; const ASym: string);
var
  Op: TSectionOp;
begin
  Op := TSectionOp.Create();
  Op.Kind := sokCall;
  Op.Sym := ASym;
  AOps.Add(Op);
end;

procedure TSectionPlan.AddCallArgs(AOps: TObjectList; const ASym: string);
var
  Op: TSectionOp;
begin
  Op := TSectionOp.Create();
  Op.Kind := sokCallArgs;
  Op.Sym := ASym;
  AOps.Add(Op);
end;

procedure TSectionPlan.AddCallSyms(AOps: TObjectList; const ASym, AA, AB: string);
var
  Op: TSectionOp;
begin
  Op := TSectionOp.Create();
  Op.Kind := sokCallSyms;
  Op.Sym := ASym;
  Op.A := AA;
  Op.B := AB;
  AOps.Add(Op);
end;

procedure TSectionPlan.AddGlobalRelease(AOps: TObjectList; const ALabel: string;
  AType: TTypeDesc; AWeak: Boolean);
var
  Op: TSectionOp;
  K: TArcReleaseKind;
begin
  K := ArcScopeExitReleaseKind(AType);
  if K = arkNone then
    Exit;
  Op := TSectionOp.Create();
  Op.Kind := sokRelease;
  Op.A := ALabel;
  Op.Off := 0;
  Op.Arc := akClass;
  Op.Ty := AType;
  if K = arkString then
    Op.Arc := akString
  else if K = arkDynArray then
    Op.Arc := akDynArray
  else if (K = arkClass) or (K = arkIntf) then
  begin
    if AWeak then
      Op.Kind := sokWeakClear;
  end
  else if K = arkRefEnv then
    Op.Off := 8
  else
    Op.Kind := sokAggregate;
  AOps.Add(Op);
end;

procedure TSectionPlan.AddZero(AOps: TObjectList; const ALabel: string; ASize: Int);
var
  Op: TSectionOp;
  Off: Int;
begin
  Off := 0;
  while Off < ASize do
  begin
    Op := TSectionOp.Create();
    Op.Kind := sokZero;
    Op.A := ALabel;
    Op.Off := Off;
    Op.Wide := Off + 8 <= ASize;
    AOps.Add(Op);
    if Op.Wide then
      Off := Off + 8
    else
      Off := Off + 1;
  end;
end;

procedure TSectionPlan.AddClassRelease(AOps: TObjectList; const ALabel: string);
var
  Op: TSectionOp;
begin
  Op := TSectionOp.Create();
  Op.Kind := sokRelease;
  Op.A := ALabel;
  Op.Arc := akClass;
  AOps.Add(Op);
end;

function TSectionPlan.ReleaseLabels(AOps: TObjectList): string;
var
  I: Int;
  Op: TSectionOp;
begin
  Result := '';
  for I := 0 to AOps.Count - 1 do
  begin
    Op := TSectionOp(AOps.Items[I]);
    if Op.Kind in [sokRelease, sokWeakClear, sokAggregate] then
    begin
      Result := Result + ' ' + Op.A;
      if Op.Off <> 0 then
        Result := Result + '+' + IntToStr(Op.Off);
    end;
  end;
end;

procedure TSectionPlan.Run(B: TMirBuilder; AOps: TObjectList);
var
  I, A: Int;
  Op: TSectionOp;
  W: TCleanupWalk;
  None: TObjectList;
begin
  None := TObjectList.Create(False);
  for I := 0 to AOps.Count - 1 do
  begin
    Op := TSectionOp(AOps.Items[I]);
    case Op.Kind of
      sokCall:
        B.CallList(Op.Sym, mtVoid, None);
      sokCallArgs:
        B.Call(Op.Sym, mtVoid, [B.R(Arg0, mtI64), B.R(Arg1, mtPtr)]);
      sokCallSyms:
        if Op.B = '' then
          B.Call(Op.Sym, mtVoid, [B.R(B.SymAddr(Op.A), mtPtr)])
        else
          B.Call(Op.Sym, mtVoid, [B.R(B.SymAddr(Op.A), mtPtr), B.R(B.SymAddr(Op.B), mtPtr)]);
      sokRelease:
        begin
          A := B.SymAddr(Op.A);
          if Op.Off <> 0 then
            A := B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(Op.Off, mtPtr));
          B.Release(Op.Arc, B.R(B.Load(mtPtr, B.R(A, mtPtr)), mtPtr));
        end;
      sokWeakClear:
        B.Call('_WeakClear', mtVoid, [B.R(B.SymAddr(Op.A), mtPtr)]);
      sokZero:
        begin
          A := B.SymAddr(Op.A);
          if Op.Off <> 0 then
            A := B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(Op.Off, mtPtr));
          if Op.Wide then
            B.Store(mtI64, B.Imm(0, mtI64), B.R(A, mtPtr))
          else
            B.Store(mtI8, B.Imm(0, mtI8), B.R(A, mtPtr));
        end;
      sokAggregate:
        begin
          W := TCleanupWalk.Create();
          try
            W.B := B;
            W.Base := B.SymAddr(Op.A);
            W.NoZero := True;    { upstream's walk at the program's end leaves the words }
            W.WalkManaged(Op.Ty, 0);
          finally
            W.Free();
          end;
        end;
    end;
  end;
  None.Free();
end;

procedure TSectionPlan.Before(B: TMirBuilder);
begin
  Self.Run(B, Pre);
end;

procedure TSectionPlan.After(B: TMirBuilder);
begin
  Self.Run(B, Post);
end;

function SynthPlain(APlan: TSectionPlan): TMirFunction;
var
  B: TMirBuilder;
begin
  Result := TMirFunction.Create(APlan.Name, mtVoid);
  B := TMirBuilder.Create(Result);
  try
    B.StartBlock('entry');
    APlan.Run(B, APlan.Pre);
    APlan.Run(B, APlan.Post);
    B.Br('exit');
    B.StartBlock('exit');
    B.RetVoid();
  finally
    B.Free();
  end;
end;

function SynthElemHook(const ASymbol: string; AElem: TTypeDesc): TMirFunction;
var
  B: TMirBuilder;
  P, N, M, Cur, Left, Mode: Int;
  W: TCleanupWalk;
begin
  Result := TMirFunction.Create(ASymbol, mtVoid);
  B := TMirBuilder.Create(Result);
  W := TCleanupWalk.Create();
  try
    P := B.AddParam(mtPtr);
    N := B.AddParam(mtI64);
    M := B.AddParam(mtI64);
    B.StartBlock('entry');
    Cur := B.Copy(mtPtr, B.R(P, mtPtr));
    Left := B.Copy(mtI64, B.R(N, mtI64));
    { the mode is a 32-bit value }
    Mode := B.Convert(moTrunc, mtI32, B.R(M, mtI64));
    B.Br('head');
    B.StartBlock('head');
    B.CondBr(B.R(B.Compare(moICmp, mcSGt, B.R(Left, mtI64), B.Imm(0, mtI64)), mtI8),
      'body', 'exit');
    B.StartBlock('body');
    B.CondBr(B.R(B.Compare(moICmp, mcNe, B.R(Mode, mtI32), B.Imm(0, mtI32)), mtI8),
      'take', 'give');
    W.B := B;
    W.Base := Cur;
    B.StartBlock('take');
    W.Retain := True;
    W.WalkManaged(AElem, 0);
    B.Br('next');
    B.StartBlock('give');
    W.Retain := False;
    W.NoZero := True;
    W.WalkManaged(AElem, 0);
    B.Br('next');
    B.StartBlock('next');
    B.CopyTo(Cur, mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(Cur, mtPtr),
      B.Imm(AElem.RawSize(), mtPtr)), mtPtr));
    B.CopyTo(Left, mtI64, B.R(B.Binary(moSub, mtI64, B.R(Left, mtI64), B.Imm(1, mtI64)), mtI64));
    B.Br('head');
    B.StartBlock('exit');
    B.RetVoid();
  finally
    W.Free();
    B.Free();
  end;
end;

function SynthThreadFini(const ASymbol, ALabel: string; AType: TTypeDesc;
  AWeak, AUnretained: Boolean): TMirFunction;
var
  B: TMirBuilder;
  A, A8, V: Int;
  K: TArcReleaseKind;
  Arc: TMirArcKind;
  W: TCleanupWalk;
begin
  Result := TMirFunction.Create(ASymbol, mtVoid);
  B := TMirBuilder.Create(Result);
  try
    B.StartBlock('entry');
    A := B.TlsAddr(ALabel);
    K := ArcScopeExitReleaseKind(AType);
    if (K = arkString) or (K = arkDynArray) or (K = arkClass) then
    begin
      Arc := akClass;
      if AType.IsString() then
        Arc := akString
      else if AType.Kind = tyDynArray then
        Arc := akDynArray;
      if AWeak then
        B.Call('_WeakClear', mtVoid, [B.R(A, mtPtr)])
      else if AUnretained then
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A, mtPtr))
      else
      begin
        V := B.Load(mtPtr, B.R(A, mtPtr));
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A, mtPtr));
        B.Release(Arc, B.R(V, mtPtr));
      end;
    end
    else if K = arkIntf then
    begin
      A8 := B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(8, mtPtr));
      if AWeak then
      begin
        B.Call('_WeakClear', mtVoid, [B.R(A, mtPtr)]);
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A8, mtPtr));
      end
      else if AUnretained then
      begin
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A, mtPtr));
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A8, mtPtr));
      end
      else
      begin
        V := B.Load(mtPtr, B.R(A, mtPtr));
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A, mtPtr));
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A8, mtPtr));
        B.Release(akClass, B.R(V, mtPtr));
      end;
    end
    else if K = arkRefEnv then
    begin
      A8 := B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(8, mtPtr));
      V := B.Load(mtPtr, B.R(A8, mtPtr));
      B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A, mtPtr));
      B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A8, mtPtr));
      B.Release(akClass, B.R(V, mtPtr));
    end
    else if K = arkAggregate then
    begin
      W := TCleanupWalk.Create();
      try
        W.B := B;
        W.Base := A;
        W.WalkManaged(AType, 0);
      finally
        W.Free();
      end;
    end;
    B.Br('exit');
    B.StartBlock('exit');
    B.RetVoid();
  finally
    B.Free();
  end;
end;

function CleanupDestroySymbol(AType: TRecordTypeDesc): string;
var
  Walk: TRecordTypeDesc;
begin
  Result := '';
  Walk := AType;
  while Walk <> nil do
  begin
    if Walk.HasDestroyMethod then
    begin
      if Walk.DestroyResolvedEmitName <> '' then
        Result := CodegenMangle(Walk.DestroyResolvedEmitName)
      else
        Result := CodegenMangle(Walk.Name) + '_Destroy';
      Exit;
    end;
    Walk := Walk.Parent;
  end;
end;

function SynthFieldCleanup(const ASymbol: string; AType: TRecordTypeDesc;
  const ADestroy: string): TMirFunction;
var
  W: TCleanupWalk;
begin
  Result := TMirFunction.Create(ASymbol, mtVoid);
  W := TCleanupWalk.Create();
  try
    W.B := TMirBuilder.Create(Result);
    try
      W.Base := W.B.AddParam(mtPtr);
      W.B.StartBlock('entry');
      if ADestroy <> '' then
        W.B.Call(ADestroy, mtVoid, [W.B.R(W.Base, mtPtr)]);
      W.WalkRecord(AType, 0);
      W.B.Br('exit');
      W.B.StartBlock('exit');
      W.B.RetVoid();
    finally
      W.B.Free();
    end;
  finally
    W.Free();
  end;
end;

end.
