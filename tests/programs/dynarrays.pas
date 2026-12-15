program dynarrays;
{ Dynamic arrays that are locals, parameters and results. }

uses
  SysUtils;

type
  TInts = array of Int64;
  TNames = array of string;

  TItem = class
  public
    N: Int64;
    constructor Create(AN: Int64);
  end;
  TItems = array of TItem;

  TBag = class
  public
    FKeep: TInts;
    procedure Keep(A: TInts);
    function Kept(): TInts;
  end;

constructor TItem.Create(AN: Int64);
begin
  N := AN;
end;

procedure TBag.Keep(A: TInts);
begin
  FKeep := A;
end;

function TBag.Kept(): TInts;
begin
  Result := FKeep;
end;

function Squares(ACount: Int64): TInts;
var
  I: Int64;
begin
  SetLength(Result, ACount);
  for I := 0 to ACount - 1 do
    Result[I] := I * I;
end;

function Sum(const A: TInts): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to High(A) do
    Result := Result + A[I];
end;

function SumByValue(A: TInts): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := Low(A) to Length(A) - 1 do
    Result := Result + A[I];
end;

procedure Grow(var A: TInts; AExtra: Int64);
var
  Old, I: Int64;
begin
  Old := Length(A);
  SetLength(A, Old + AExtra);
  for I := Old to Old + AExtra - 1 do
    A[I] := 100 + I;
end;

function Joined(const A: TNames): string;
var
  I: Int64;
begin
  Result := '';
  for I := 0 to Length(A) - 1 do
  begin
    if I > 0 then
      Result := Result + ',';
    Result := Result + A[I];
  end;
end;

procedure Locals();
var
  A, B: TInts;
  Names: TNames;
  Items: TItems;
  I, T: Int64;
begin
  SetLength(A, 4);
  for I := 0 to 3 do
    A[I] := I + 1;
  B := A;                       { the same block, two references }
  B[0] := 50;
  WriteLn(A[0], ' ', Length(B), ' ', Sum(A), ' ', SumByValue(B));
  Grow(A, 2);                   { A moves, B keeps the old block }
  WriteLn(Length(A), ' ', Length(B), ' ', A[5], ' ', Sum(A));
  B := nil;
  WriteLn(Length(B));
  SetLength(Names, 3);
  Names[0] := 'a';
  Names[1] := 'b' + IntToStr(Length(A));
  Names[2] := Names[1];
  WriteLn(Joined(Names));
  SetLength(Names, 1);
  WriteLn(Joined(Names));
  SetLength(Items, 2);
  Items[0] := TItem.Create(7);
  Items[1] := TItem.Create(8);
  T := 0;
  for I := 0 to High(Items) do
    T := T + Items[I].N;
  WriteLn(T);
end;

procedure Results();
var
  S: TInts;
  Bag: TBag;
begin
  S := Squares(5);
  WriteLn(Length(S), ' ', S[4], ' ', Sum(S));
  WriteLn(Sum(Squares(4)));
  Bag := TBag.Create();
  Bag.Keep(S);
  S := nil;
  WriteLn(Sum(Bag.Kept()));
  S := Bag.Kept();
  WriteLn(Length(S));
  Bag.Keep(Squares(3));
  WriteLn(Length(Bag.FKeep), ' ', Length(S));
  Bag.Free();
end;

procedure OutOfRange();
var
  A: TInts;
begin
  SetLength(A, 2);
  try
    A[2] := 1;
  except
    WriteLn('range');
  end;
  try
    WriteLn(A[5]);
  except
    WriteLn('range');
  end;
end;

procedure Unwound();
var
  A: TInts;
  N: TNames;
begin
  SetLength(A, 3);
  SetLength(N, 2);
  N[0] := 'x' + IntToStr(Length(A));
  raise Exception.Create('gone');
end;

begin
  Locals();
  Results();
  OutOfRange();
  try
    Unwound();
  except
    WriteLn('caught');
  end;
end.
