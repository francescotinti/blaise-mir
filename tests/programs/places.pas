program Places;

{ Fields as places (Inc, Dec, var and out arguments) and comparisons with
  an object a call returns. }

uses
  SysUtils;

type
  TNode = class
  public
    FId: Int;
    FCount: Int;
    FSmall: Int8;
    FWide: UInt16;
    FName: string;
    FNext: TNode;
    constructor Create(AId: Int);
    destructor Destroy; override;
    function Make(AId: Int): TNode;
    function Next: TNode;
    function Step: Int;
    procedure Bump;
    procedure Rename;
    function SameAsNew: Boolean;
  end;

procedure Twice(var N: Int);
begin
  N := N * 2;
end;

procedure Fill(out S: string; N: Int);
begin
  S := 'filled ' + IntToStr(N);
end;

procedure Swap(var A, B: TNode);
var
  T: TNode;
begin
  T := A;
  A := B;
  B := T;
end;

procedure Narrow(var N: Int8);
begin
  N := N - 100;
end;

constructor TNode.Create(AId: Int);
begin
  FId := AId;
end;

destructor TNode.Destroy;
begin
  WriteLn('  gone ', FId);
end;

function TNode.Make(AId: Int): TNode;
begin
  Result := TNode.Create(AId);
end;

function TNode.Next: TNode;
begin
  Result := FNext;
end;

function TNode.Step: Int;
begin
  Inc(FCount, 10);
  Result := FCount;
end;

procedure TNode.Bump;
begin
  Inc(FCount);
  Dec(FSmall, 100);
  Inc(FWide, 65535);
  Inc(FCount, Step());
  Twice(FCount);
  Narrow(FSmall);
end;

procedure TNode.Rename;
begin
  Fill(FName, FCount);
end;

function TNode.SameAsNew: Boolean;
begin
  Result := Make(70) = Self;
end;

function Outside(A, B: TNode): Int;
begin
  Inc(A.FCount, 5);
  Dec(A.FNext.FCount);
  Twice(A.FNext.FCount);
  Fill(B.FName, A.FCount);
  Swap(A.FNext, B.FNext);
  Result := A.FCount;
end;

function Compare(A: TNode): Int;
begin
  if A.Make(1) = nil then
    Result := 1;
  if A.Make(2) <> A.Make(3) then
    Result := Result + 10;
  if A.Next() = A.FNext then
    Result := Result + 100;
  if (A.Make(4) <> nil) and (A.Next() <> A.Make(5)) then
    Result := Result + 1000;
  while A.Make(6) = A do
    Result := -1;
end;

var
  A, B, C: TNode;

begin
  A := TNode.Create(100);
  B := TNode.Create(200);
  C := TNode.Create(300);
  A.FNext := B;
  A.Bump();
  A.Bump();
  A.Rename();
  WriteLn(A.FCount, ' ', A.FSmall, ' ', A.FWide, ' ', A.FName);
  WriteLn(Outside(A, C), ' ', B.FCount, ' ', C.FName, ' ', A.FNext = nil, ' ', C.FNext = B);
  A.FNext := B;
  WriteLn(Compare(A), ' ', A.SameAsNew());
  A.FNext := nil;
  C.FNext := nil;
  A.Free();
  B.Free();
  C.Free();
end.
