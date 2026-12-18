program arrconst;

{ An array constant given to a dynamic array: the array gets a copy of the
  elements, so writing it leaves the constant as it was. }

type
  TNames = array of string;
  TNums = array of Int;
  TKeep = record
    Names: TNames;
  end;

const
  Words: array of string = ('one', 'two', 'three');
  Primes: array[0..3] of Int = (2, 3, 5, 7);

procedure Show(const A: TNames);
var
  I: Int;
begin
  for I := 0 to High(A) do
    Write(A[I], ' ');
  WriteLn(Length(A));
end;

procedure Change(A: TNames);
begin
  A[0] := A[0] + '!';
  Show(A);
end;

function Made(): TNames;
begin
  Result := Words;
end;

function Left(): TNames;
begin
  Exit(Words);
end;

function Sum(const A: TNums): Int;
var
  I: Int;
begin
  Result := 0;
  for I := 0 to High(A) do
    Result := Result + A[I];
end;

procedure Run();
const
  Local: array[0..1] of string = ('x', 'y');
var
  A, B: TNames;
  N: TNums;
  K: TKeep;
  I: Int;
begin
  A := Words;
  A[0] := A[0] + ' changed';
  WriteLn(A[0], ' / ', Words[0]);
  B := A;
  A := Words;
  WriteLn(A[0], ' / ', B[0]);
  Change(Words);
  Show(Words);
  Show(Made());
  Show(Left());
  K.Names := Local;
  SetLength(K.Names, 3);
  K.Names[2] := 'z' + K.Names[0];
  Show(K.Names);
  N := Primes;
  N[0] := 100;
  WriteLn(Sum(N), ' ', Sum(Primes), ' ', Primes[0]);
  for I := 1 to 3 do
  begin
    A := Local;
    A[1] := A[1] + IntToStr(I);
  end;
  Show(A);
end;

begin
  Run();
end.
