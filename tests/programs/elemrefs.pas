program elemrefs;
type
  TLimbs = array of UInt32;
  TNames = array of string;
procedure Wipe(var A: TLimbs);
var
  I: Int64;
begin
  for I := 0 to Length(A) - 1 do
    A[I] := 0;
  SetLength(A, 1);
end;
procedure Swap(var A, B: string);
var
  T: string;
begin
  T := A;
  A := B;
  B := T;
end;
function Run(N: Int64): Int64;
var
  Table: array[0..3] of TLimbs;
  Names: array[0..2] of string;
  Dyn: TNames;
  K: Int64;
begin
  for K := 0 to 3 do
    SetLength(Table[K], N + K);
  Table[2][1] := 7;
  Wipe(Table[2]);
  Names[0] := 'a' + IntToStr(N);
  Names[1] := 'b' + IntToStr(N);
  Swap(Names[0], Names[1]);
  SetLength(Dyn, 2);
  Dyn[0] := 'x' + IntToStr(N);
  Dyn[1] := 'y' + IntToStr(N);
  Swap(Dyn[0], Dyn[1]);
  Swap(Dyn[1], Names[2]);
  WriteLn(Names[0], Names[1], Names[2], Dyn[0], Dyn[1], '.');
  Result := Length(Table[2]) + Length(Table[3]) + Table[2][0];
end;
begin
  WriteLn(Run(3));
end.
