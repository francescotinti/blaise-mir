program openarr3;
uses SysUtils;
type
  TP = record
    X, Y: Int64;
  end;
function SumB(const A: array of Byte): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to High(A) do
    Result := Result * 2 + A[I];
end;
function SumI(A: array of Int64): Int64;
var
  I: Int64;
begin
  Result := Length(A);
  for I := 0 to High(A) do
    Result := Result + A[I];
end;
function SumS(A: array of string): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to High(A) do
    Result := Result + Length(A[I]);
end;
function Fwd(const A: array of string): Int64;
begin
  Result := SumS(A);
end;
function Dyn(N: Int64): Int64;
var
  D: array of Int64;
  B: Byte;
begin
  SetLength(D, 3);
  D[0] := N;
  B := 7;
  Result := SumI(D) + SumI([N, 2, N * 3]) + SumB([1, B, 255]) + SumI([]) + SumS(['a', IntToStr(N)]);
end;
begin
  WriteLn(Dyn(5), ' ', Fwd(['x', 'yy']));
end.
