program frees2;
{ Free of what a call hands over: the items of a list freed one by one
  before the list, as destructors of containers do. }

uses
  SysUtils, Classes, Contnrs;

type
  TItem = class
  public
    Name: string;
    constructor Create(const AName: string);
    destructor Destroy; override;
  end;

  TBag = class
  private
    FItems: TObjectList;
  public
    constructor Create();
    destructor Destroy; override;
    procedure Add(const AName: string);
    function Get(AIndex: Int64): TItem;
    function Count(): Int64;
  end;

var
  Destroyed: Int64;

constructor TItem.Create(const AName: string);
begin
  inherited Create();
  Name := AName;
end;

destructor TItem.Destroy;
begin
  Destroyed := Destroyed + 1;
  inherited Destroy();
end;

constructor TBag.Create();
begin
  inherited Create();
  FItems := TObjectList.Create(False);
end;

destructor TBag.Destroy;
var
  I: Int64;
begin
  for I := 0 to FItems.Count - 1 do
    Self.Get(I).Free();
  FItems.Free();
  inherited Destroy();
end;

procedure TBag.Add(const AName: string);
begin
  FItems.Add(TItem.Create(AName));
end;

function TBag.Get(AIndex: Int64): TItem;
begin
  Result := TItem(FItems.Items[AIndex]);
end;

function TBag.Count(): Int64;
begin
  Result := FItems.Count;
end;

function MakeItem(const AName: string): TItem;
begin
  Result := TItem.Create(AName);
end;

procedure Run();
var
  Bag: TBag;
begin
  Bag := TBag.Create();
  Bag.Add('one');
  Bag.Add('two');
  Bag.Add('three');
  WriteLn(Bag.Count(), ' ', Bag.Get(1).Name);
  MakeItem('made and dropped').Free();
  WriteLn(Destroyed);
  Bag.Free();
  WriteLn(Destroyed);
end;

begin
  Run();
end.
