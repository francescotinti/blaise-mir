program floatfns;
{ Trunc, Round, Sqrt and Abs of a 32-bit float and of a 64-bit one. }
uses
  SysUtils;
function T32(A: Float32): Int;
begin
  Result := Trunc(A);
end;
function R32(A: Float32): Int;
begin
  Result := Round(A);
end;
function T64(A: Float64): Int64;
begin
  Result := Trunc(A);
end;
function R64(A: Float64): Int;
begin
  Result := Round(A * 2.0);
end;
function Root(A: Float32): Float32;
begin
  Result := Sqrt(A);
end;
function Hyp(A, B: Float32): Float32;
begin
  Result := Sqrt(A * A + B * B);
end;
function Mag(A: Float32): Float32;
begin
  Result := Abs(A);
end;
function MagD(A: Float64): Float64;
begin
  Result := Abs(A) + Sqrt(A * A);
end;
var
  F: Float32;
  N: Int;
begin
  WriteLn(T32(2.75), ' ', T32(-2.75), ' ', R32(2.5), ' ', R32(3.5), ' ', R32(-2.5));
  WriteLn(T64(1234567.89), ' ', R64(1.25), ' ', R64(1.75));
  WriteLn(FloatToStr(Root(2.0)), ' ', FloatToStr(Hyp(3.0, 4.0)), ' ', FloatToStr(Root(0.1)));
  WriteLn(FloatToStr(Mag(-1.5)), ' ', FloatToStr(Mag(1.5)), ' ', FloatToStr(MagD(-2.5)));
  F := 7.9;
  N := Trunc(F) + Round(F);
  WriteLn(N, ' ', Trunc(F * 10.0), ' ', Round(F / 3.0));
  WriteLn(FloatToStr(Sqrt(F)), ' ', FloatToStr(Abs(F - 10.0)));
end.
