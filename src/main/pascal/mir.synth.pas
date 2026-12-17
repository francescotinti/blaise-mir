{ Routines no declaration stands for: the ones a backend makes up from the
  shape of a type.  Built straight in the IR, to do what upstream's do. }
unit mir.synth;

interface

uses
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen, blaise.codegen.arcshapes,
  mir.types, mir.instr, mir.build;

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

{ what the word holds is given up, and the word is nil afterwards }
procedure TCleanupWalk.ReleaseAt(AOffset: Int; AKind: TMirArcKind);
var
  A: Int;
begin
  A := Place(AOffset);
  B.Release(AKind, B.R(B.Load(mtPtr, B.R(A, mtPtr)), mtPtr));
  B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A, mtPtr));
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
