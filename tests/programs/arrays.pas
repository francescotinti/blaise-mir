program Arrays;

{ Arrays that are fields of an object, through the IR: elements read and
  written with their range checks, Length, High and Low, SetLength. }

uses
  SysUtils;

type
  TPt = record
    X, Y: Int32;
  end;

  TNode = class
  public
    FId: Int;
    destructor Destroy; override;
  end;

  TBag = class
  public
    FInts: array of Int;
    FSmall: array of Int16;
    FNames: array of string;
    FNodes: array of TNode;
    FPts: array of TPt;
    FTab: array[0..7] of Int32;
    FOff: array[3..6] of UInt8;
    FLabels: array[1..3] of string;
    FCount: Int;
    procedure Grow(N: Int);
    procedure Push(V: Int);
    function Sum: Int;
    procedure Name(I: Int; const S: string);
    function Joined: string;
    procedure Adopt(I: Int; N: TNode);
    function Ids: Int;
    procedure Fill;
    function Tab(I: Int): Int;
    function Bounds: Int;
    function Get(I: Int): Int;
    procedure Put(I, V: Int);
  end;

var
  Log: string;

destructor TNode.Destroy;
begin
  Log := Log + ' -' + IntToStr(FId);
end;

function MakeNode(AId: Int): TNode;
begin
  Result := TNode.Create();
  Result.FId := AId;
end;

procedure TBag.Grow(N: Int);
begin
  SetLength(FInts, N);
  SetLength(FSmall, N);
  SetLength(FNames, N);
  SetLength(FNodes, N);
  SetLength(FPts, N);
end;

procedure TBag.Push(V: Int);
begin
  if FCount >= Length(FInts) then
    SetLength(FInts, FCount * 2 + 4);
  FInts[FCount] := V;
  Inc(FCount);
end;

function TBag.Sum: Int;
var
  I: Int;
begin
  Result := 0;
  for I := 0 to FCount - 1 do
    Result := Result + FInts[I];
  Result := Result * 1000 + Length(FInts) + High(FInts) + Low(FInts);
end;

procedure TBag.Name(I: Int; const S: string);
begin
  FNames[I] := S;
  FNames[I] := FNames[I] + '.' + IntToStr(I);
  FSmall[I] := Length(FNames[I]) * 30000;
end;

function TBag.Joined: string;
var
  I: Int;
begin
  Result := '';
  for I := 0 to High(FNames) do
    Result := Result + '[' + FNames[I] + ':' + IntToStr(FSmall[I]) + ']';
end;

procedure TBag.Adopt(I: Int; N: TNode);
begin
  FNodes[I] := N;
  FNodes[I].FId := FNodes[I].FId + 1;
  FPts[I].X := I;
  FPts[I].Y := -I;
end;

function TBag.Ids: Int;
var
  I: Int;
begin
  Result := 0;
  for I := 0 to Length(FNodes) - 1 do
    if FNodes[I] <> nil then
      Result := Result + FNodes[I].FId + FPts[I].X * 100 + FPts[I].Y;
end;

procedure TBag.Fill;
var
  I: Int;
begin
  for I := 0 to 7 do
    FTab[I] := I * I - 20;
  for I := Low(FOff) to High(FOff) do
    FOff[I] := I * 60;
  FLabels[1] := 'one';
  FLabels[3] := FLabels[1] + FLabels[2] + '!';
end;

function TBag.Tab(I: Int): Int;
begin
  Result := FTab[I] + FOff[I mod 4 + 3] + Length(FLabels[I mod 3 + 1]);
end;

function TBag.Bounds: Int;
begin
  Result := Length(FTab) * 10000 + High(FTab) * 1000 + Low(FOff) * 100 + High(FOff) * 10 +
    Length(FLabels);
end;

function TBag.Get(I: Int): Int;
begin
  Result := FInts[I];
end;

procedure TBag.Put(I, V: Int);
begin
  FInts[I] := V;
end;

{ the array reached through another object, not Self }
function Outside(B: TBag; I: Int): Int;
begin
  B.FInts[I] := B.FInts[I] + 5;
  B.FTab[I] := B.FTab[I] * 2;
  B.FNames[I] := B.FNames[I] + '~';
  Result := B.FInts[I] + B.FTab[I] + Length(B.FNames[I]) + Length(B.FInts) + High(B.FNames);
end;

function Checked(B: TBag; I: Int): string;
begin
  Result := 'ok';
  try
    B.Put(I, 1);
    Result := Result + IntToStr(B.Get(I));
  except
    on E: Exception do
      Result := 'range ' + IntToStr(I);
  end;
end;

function CheckedTab(B: TBag; I: Int): string;
begin
  try
    Result := IntToStr(B.Tab(I));
  except
    on E: Exception do
      Result := 'range ' + IntToStr(I);
  end;
end;

var
  B, Empty: TBag;
  I: Int;
begin
  B := TBag.Create();
  for I := 1 to 20 do
    B.Push(I * 3);
  WriteLn(B.Sum());
  B.Grow(3);
  B.FCount := 3;
  WriteLn(B.Sum());
  B.Name(0, 'a');
  B.Name(2, 'ccc');
  WriteLn(B.Joined());
  B.Adopt(0, MakeNode(10));
  B.Adopt(2, MakeNode(30));
  B.Adopt(0, MakeNode(50));
  WriteLn(B.Ids(), Log);
  B.Fill();
  WriteLn(B.Tab(3), ' ', B.Tab(6), ' ', B.Bounds());
  WriteLn(Outside(B, 1), ' ', Outside(B, 2));
  WriteLn(Checked(B, 0), ' ', Checked(B, 2), ' ', Checked(B, 3), ' ', Checked(B, -1));
  WriteLn(CheckedTab(B, 3), ' ', CheckedTab(B, 2), ' ', CheckedTab(B, 7), ' ', CheckedTab(B, 8));
  Empty := TBag.Create();
  WriteLn(Checked(Empty, 0), ' ', Empty.Sum());
  B.Grow(1);
  WriteLn(B.Joined(), Log);
  B.Grow(0);
  WriteLn(Log);
  Empty.Free();
  B.Free();
  WriteLn(Log);
end.
