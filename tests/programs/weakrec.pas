program weakrec;

{ Weak fields: a place that holds no reference and is cleared when the
  object goes.  SetLength of an array of records with counted fields. }

uses
  SysUtils;

type
  TNode = class
    [weak] FParent: TNode;
    FName: string;
    constructor Create(AParent: TNode; const AName: string);
    function Up(): TNode;
    function Depth(): Int64;
    function Path(): string;
    procedure Adopt(AParent: TNode);
    procedure Orphan();
  end;

  TTok = record
    Kind: Int64;
    Text: string;
  end;

  TBag = class
    FToks: array of TTok;
    FCount: Int64;
    procedure Push(AKind: Int64; const AText: string);
    function Join(): string;
    procedure Shrink(N: Int64);
  end;

constructor TNode.Create(AParent: TNode; const AName: string);
begin
  FParent := AParent;
  FName := AName;
end;

function TNode.Up(): TNode;
begin
  Result := FParent;
end;

function TNode.Depth(): Int64;
var
  S: TNode;
begin
  Result := 0;
  S := Self;
  while S <> nil do
  begin
    Result := Result + 1;
    S := S.FParent;
  end;
end;

function TNode.Path(): string;
begin
  if FParent = nil then
    Result := FName
  else
    Result := FParent.Path() + '/' + FName;
end;

procedure TNode.Adopt(AParent: TNode);
begin
  Self.FParent := AParent;
end;

procedure TNode.Orphan();
begin
  FParent := nil;
end;

procedure TBag.Push(AKind: Int64; const AText: string);
begin
  if FCount >= Length(FToks) then
    SetLength(FToks, FCount * 2 + 2);
  FToks[FCount].Kind := AKind;
  FToks[FCount].Text := AText;
  FCount := FCount + 1;
end;

function TBag.Join(): string;
var
  I: Int64;
begin
  Result := IntToStr(Length(FToks)) + ':';
  for I := 0 to FCount - 1 do
    Result := Result + FToks[I].Text + IntToStr(FToks[I].Kind);
end;

procedure TBag.Shrink(N: Int64);
begin
  SetLength(FToks, N);
  if FCount > N then
    FCount := N;
end;

var
  Root, Mid, Leaf, Other: TNode;
  Bag: TBag;
  I: Int64;
begin
  Root := TNode.Create(nil, 'root');
  Mid := TNode.Create(Root, 'mid');
  Leaf := TNode.Create(Mid, 'leaf');
  WriteLn(Leaf.Depth(), ' ', Leaf.Path(), ' ', Leaf.Up().FName);
  Other := TNode.Create(nil, 'other');
  Leaf.Adopt(Other);
  WriteLn(Leaf.Depth(), ' ', Leaf.Path());
  Other.Free();
  Other := nil;
  { the parent is gone: the weak field reads nil }
  WriteLn(Leaf.Depth(), ' ', Leaf.Path(), ' ', Leaf.Up() = nil);
  Leaf.Adopt(Mid);
  Mid.Orphan();
  WriteLn(Leaf.Depth(), ' ', Leaf.Path());
  Leaf.Free();
  Mid.Free();
  Root.Free();
  Bag := TBag.Create();
  for I := 1 to 9 do
    Bag.Push(I, 'tok' + IntToStr(I * 7));
  WriteLn(Bag.Join());
  Bag.Shrink(3);
  WriteLn(Bag.Join());
  Bag.Shrink(0);
  WriteLn(Bag.Join());
  Bag.Free();
end.
