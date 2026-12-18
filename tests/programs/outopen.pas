program outopen;

{ An open array passed by reference: the routine writes the caller's
  elements.  A fixed array of floats, of integers, a dynamic array. }

type
  TReader = class
  public
    FBase: Int64;
    procedure ReadSome(AStart: Int64; out AValues: array of Float64; out ACount: Int64);
    function Last(AStart: Int64): Int64;
    procedure Pair(AStart: Int64; out A, B: Int64);
  end;

procedure TReader.ReadSome(AStart: Int64; out AValues: array of Float64; out ACount: Int64);
var
  N: Int64;
  V: Float64;
begin
  ACount := 0;
  N := 0;
  while N < AStart do
  begin
    V := FBase + N * 1.5;
    if N <= High(AValues) then
      AValues[N] := V;
    N := N + 1;
  end;
  ACount := N;
end;

function TReader.Last(AStart: Int64): Int64;
var
  V: array[0..7] of Float64;
  N: Int64;
begin
  ReadSome(AStart, V, N);
  if N < 1 then
    Exit(-1);
  Result := Trunc(V[N - 1]);
end;

procedure TReader.Pair(AStart: Int64; out A, B: Int64);
var
  V: array[0..7] of Float64;
  N: Int64;
begin
  A := 0;
  B := 0;
  ReadSome(AStart, V, N);
  if N >= 2 then
  begin
    A := Trunc(V[N - 2]);
    B := Trunc(V[N - 1]);
  end;
end;

procedure Fill(var A: array of Int32; AWith: Int32);
var
  I: Int64;
begin
  for I := Low(A) to High(A) do
    A[I] := AWith + Int32(I);
end;

procedure Bump(var A: array of Int64);
var
  I: Int64;
begin
  for I := 0 to High(A) do
    A[I] := A[I] * 2 + 1;
end;

procedure Run;
var
  R: TReader;
  X, Y: Int64;
  F: array[1..4] of Int32;
  D: array of Int64;
begin
  R := TReader.Create();
  R.FBase := 10;
  WriteLn(R.Last(0), ' ', R.Last(1), ' ', R.Last(5));
  R.Pair(4, X, Y);
  WriteLn(X, ' ', Y);
  Fill(F, 7);
  WriteLn(F[1], ' ', F[4]);
  SetLength(D, 3);
  D[0] := 1; D[1] := 2; D[2] := 3;
  Bump(D);
  Bump(D);
  WriteLn(D[0], ' ', D[1], ' ', D[2]);
  R.Free();
end;

begin
  Run();
end.
