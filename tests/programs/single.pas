program single;
{ Arithmetic whose result is a 32-bit float: worked out at 32 bits when
  both sides are, each side narrowed when one is wider. }
uses
  SysUtils;
function Add(A, B: Float32): Float32;
begin
  Result := A + B;
end;
function Mix(A: Float32; D: Float64; N: Int): Float32;
begin
  Result := A * D + N;
end;
function Neg(A: Float32): Float32;
begin
  Result := -A;
end;
function Less(A, B: Float32): Boolean;
begin
  Result := A + 1.0 < B * 2.0;
end;
function Pass(A, B: Float32): Float32;
begin
  Result := Add(A * B, A / B);
end;
function Wide(A, B: Float32): Float64;
begin
  Result := A - B;
end;
function Rem(A, B: Float32): Float32;
begin
  Result := A mod B;
end;
function Scale(A: Float32; N: Int): Float32;
begin
  Result := A * N - 1;
end;
function Chain(A, B, C: Float32): Float32;
begin
  Result := (A + B) * (C - A) / (B + C) - -A;
end;
var
  X, Y: Float32;
  D: Float64;
begin
  X := 0.1;
  Y := 0.2;
  { at 32 bits this sum is not the 64-bit one }
  WriteLn(FloatToStr(Add(X, Y)));
  D := X + Y;
  WriteLn(FloatToStr(D));
  D := X;
  D := D + Y;
  WriteLn(FloatToStr(D));
  WriteLn(FloatToStr(Mix(1.5, 2.25, 3)));
  WriteLn(FloatToStr(Neg(X)), ' ', FloatToStr(Neg(0.0)));
  WriteLn(Less(1.0, 2.0), ' ', Less(5.0, 1.0));
  WriteLn(FloatToStr(Pass(3.0, 7.0)));
  WriteLn(FloatToStr(Wide(1.0, 0.7)));
  WriteLn(FloatToStr(Rem(7.5, 2.0)));
  WriteLn(FloatToStr(Scale(1.1, 3)));
  WriteLn(FloatToStr(Chain(1.1, 2.2, 3.3)));
  X := X * 3.0;
  WriteLn(FloatToStr(X));
  X := 16777216.0;
  X := X + 1.0;
  WriteLn(FloatToStr(X));
end.
