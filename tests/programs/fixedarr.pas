program fixedarr;
uses SysUtils;
type
  TLimbs = array[0..11] of UInt32;
  TQ = array[0..7] of UInt64;
  TM = class
    FN: TLimbs;
    procedure Mul(var R: TLimbs; const A, B: TLimbs);
    function Top(const A: TLimbs): UInt32;
  end;
procedure Clear(var R: TLimbs);
var
  I: Int64;
begin
  for I := 0 to 11 do
    R[I] := 0;
end;
procedure Copy8(var Q: TQ; const S: TQ);
begin
  Q := S;
  Q[0] := Q[0] + 1;
end;
function Sum(A: TLimbs): Int64;
var
  I: Int64;
begin
  Result := 0;
  A[0] := 100;
  for I := 0 to High(A) do
    Result := Result + A[I];
end;
function Make(N: UInt32): TLimbs;
var
  I: Int64;
begin
  for I := 0 to 11 do
    Result[I] := N + I;
end;
procedure TM.Mul(var R: TLimbs; const A, B: TLimbs);
var
  I: Int64;
  T: TLimbs;
begin
  Clear(T);
  for I := 0 to 11 do
    T[I] := A[I] * B[11 - I] + FN[I];
  R := T;
end;
function TM.Top(const A: TLimbs): UInt32;
begin
  Result := A[11] + Length(A);
end;
var
  GX: TLimbs;
procedure Run();
var
  M: TM;
  X, Y, Z: TLimbs;
  Q1, Q2: TQ;
  I: Int64;
begin
  M := TM.Create();
  X := Make(3);
  Y := Make(7);
  for I := 0 to 11 do
    M.FN[I] := I * 2;
  M.Mul(Z, X, Y);
  M.Mul(M.FN, Z, Make(9));
  GX := Z;
  M.Mul(GX, GX, M.FN);
  X := GX;
  WriteLn(Z[0], ' ', Z[11], ' ', M.Top(Z), ' ', Sum(Z), ' ', Z[0], ' ', Sum(Make(2)), ' ', M.Top(M.FN), ' ', X[5]);
  Q2[0] := 5;
  Q2[7] := 9;
  Copy8(Q1, Q2);
  WriteLn(Q1[0], ' ', Q1[7]);
  GX := Make(1);
  WriteLn(Sum(GX));
  M.Free();
end;
var
  M: TM;
  X, Y, Z: TLimbs;
  Q1, Q2: TQ;
  I: Int64;
begin
  Run();
  M := TM.Create();
  X := Make(3);
  Y := Make(7);
  for I := 0 to 11 do
    M.FN[I] := I;
  M.Mul(Z, X, Y);
  WriteLn(Z[0], ' ', Z[11], ' ', M.Top(Z), ' ', Sum(Z), ' ', Z[0]);
  Q2[0] := 5;
  Q2[7] := 9;
  Copy8(Q1, Q2);
  WriteLn(Q1[0], ' ', Q1[7]);
  M.Free();
end.
