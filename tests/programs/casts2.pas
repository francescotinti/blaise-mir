program casts2;
{ An object a call hands over, cast to its class or only tested with is;
  and characters stored as bytes through a raw pointer. }

uses
  SysUtils, Classes, contnrs, Generics.Collections;

type
  TNode = class
  public
    Name: string;
    constructor Create(const AName: string);
  end;
  TLeaf = class(TNode)
  public
    Weight: Int64;
  end;
  TPool = class
  private
    FItems: TObjectList;
  public
    constructor Create;
    destructor Destroy; override;
    function Add(const AName: string; AWeight: Int64): Int64;
    function Get(AIndex: Int64): TObject;
    function Make(const AName: string): TNode;
    function LeafName(AIndex: Int64): string;
    function Leaves(): Int64;
    function Fresh(const AName: string): string;
  end;

type
  TBag = class
  private
    FArr: array of TNode;
    FList: TList<TNode>;
  public
    procedure Fill(ACount: Int64);
    function DropArr(): Int64;
    function DropList(): Int64;
  end;

constructor TNode.Create(const AName: string);
begin
  Name := AName;
end;

constructor TPool.Create;
begin
  FItems := TObjectList.Create(True);
end;

destructor TPool.Destroy;
begin
  FItems.Free();
  inherited Destroy();
end;

function TPool.Add(const AName: string; AWeight: Int64): Int64;
var
  L: TLeaf;
begin
  if AWeight < 0 then
    Exit(FItems.Add(TNode.Create(AName)));
  L := TLeaf.Create(AName);
  L.Weight := AWeight;
  Result := FItems.Add(L);
end;

function TPool.Get(AIndex: Int64): TObject;
begin
  Result := FItems.Items[AIndex];
end;

function TPool.Make(const AName: string): TNode;
begin
  Result := TLeaf.Create(AName);
end;

function TPool.LeafName(AIndex: Int64): string;
var
  L: TLeaf;
begin
  Result := TNode(Get(AIndex)).Name;
  if Get(AIndex) is TLeaf then
  begin
    L := TLeaf(Get(AIndex));
    Result := Result + '=' + IntToStr(L.Weight);
  end;
end;

function TPool.Leaves(): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to FItems.Count - 1 do
    if Get(I) is TLeaf then
      Result := Result + 1;
end;

function TPool.Fresh(const AName: string): string;
var
  N: TNode;
begin
  if Make(AName) is TLeaf then
    Result := 'leaf '
  else
    Result := 'node ';
  N := TNode(Make(AName + '2'));
  Result := Result + N.Name;
  N.Free();
end;

procedure TBag.Fill(ACount: Int64);
var
  I: Int64;
begin
  SetLength(FArr, ACount);
  FList := TList<TNode>.Create();
  for I := 0 to ACount - 1 do
  begin
    if I <> 1 then
      FArr[I] := TNode.Create('a' + IntToStr(I));
    FList.Add(TNode.Create('l' + IntToStr(I)));
  end;
end;

function TBag.DropArr(): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to Length(FArr) - 1 do
    if FArr[I] <> nil then
    begin
      FArr[I].Free();
      if FArr[I] = nil then
        Result := Result + 1;
    end;
  SetLength(FArr, 0);
end;

function TBag.DropList(): Int64;
var
  I: Int64;
begin
  Result := FList.Count;
  for I := 0 to FList.Count - 1 do
    FList[I].Free();
  FList.Free();
end;

procedure Put16(var ABuf: string; AOff: Int64; AVal: Int64);
var
  P: PChar;
  K: Int64;
begin
  P := PChar(ABuf);
  K := AOff;
  P[K] := Chr(AVal and $FF);
  K := K + 1;
  P[K] := Chr((AVal shr 8) and $FF);
  P[K + 1] := 'x';
end;

var
  Pool: TPool;
  Bag: TBag;
  S: string;
  I: Int64;
begin
  Bag := TBag.Create();
  Bag.Fill(4);
  WriteLn(Bag.DropArr(), ' ', Bag.DropList());
  Bag.Free();
  Pool := TPool.Create();
  Pool.Add('a', 3);
  Pool.Add('b', -1);
  Pool.Add('c', 5);
  for I := 0 to 2 do
    Write(Pool.LeafName(I), ' ');
  WriteLn(Pool.Leaves());
  WriteLn(Pool.Fresh('n'));
  Pool.Free();
  S := 'abcdef' + IntToStr(1);
  Put16(S, 1, 16706);
  WriteLn(S);
end.
