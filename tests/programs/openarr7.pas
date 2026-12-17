program openarr7;
uses SysUtils;
type
  TPt = record
    X, Y: Int64;
  end;
  TNamed = record
    Name: string;
    V: Int64;
  end;
procedure Fill(var A: array of UInt32; Seed: UInt32);
var
  I: Int32;
begin
  for I := 0 to High(A) do
    A[I] := Seed + UInt32(I);
  A[0] := A[0] xor A[High(A)];
end;
procedure Bytes(var A: array of Byte);
var
  I: Int32;
begin
  for I := 0 to Length(A) - 1 do
    A[I] := Byte(I * 3);
  Inc(A[1]);
end;
function SumF(const A: array of Float64): Float64;
var
  I: Int32;
begin
  Result := 0;
  for I := 0 to High(A) do
    Result := Result + A[I];
end;
function SumP(const A: array of TPt): Int64;
var
  I: Int32;
begin
  Result := 0;
  for I := 0 to High(A) do
    Result := Result + A[I].X * A[I].Y;
end;
function Names(const A: array of TNamed): string;
var
  I: Int32;
  N: TNamed;
begin
  Result := '';
  for I := 0 to High(A) do
  begin
    N := A[I];
    Result := Result + N.Name + IntToStr(A[I].V);
  end;
end;
procedure Run();
var
  W: array[0..3] of UInt32;
  Bt: array[0..4] of Byte;
  P: array[0..1] of TPt;
  I: Int32;
begin
  Fill(W, 10);
  for I := 0 to 3 do WriteLn(W[I]);
  Bytes(Bt);
  for I := 0 to 4 do WriteLn(Bt[I]);
  WriteLn(FloatToStr(SumF([1.5, 2.25, 3.0])));
  P[0].X := 2; P[0].Y := 3; P[1].X := 4; P[1].Y := 5;
  WriteLn(SumP(P));
end;
var
  W: array[0..3] of UInt32;
  Bt: array[0..4] of Byte;
  P: array[0..1] of TPt;
  N: array[0..1] of TNamed;
  I: Int32;
begin
  Run();
  Fill(W, 10);
  for I := 0 to 3 do WriteLn(W[I]);
  Bytes(Bt);
  for I := 0 to 4 do WriteLn(Bt[I]);
  WriteLn(FloatToStr(SumF([1.5, 2.25, 3.0])));
  P[0].X := 2; P[0].Y := 3; P[1].X := 4; P[1].Y := 5;
  WriteLn(SumP(P));
  N[0].Name := 'a'; N[0].V := 1; N[1].Name := 'b' + IntToStr(2); N[1].V := 2;
  WriteLn(Names(N));
end.
