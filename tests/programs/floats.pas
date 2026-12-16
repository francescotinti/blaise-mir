program floats;

{ 64-bit floats: arguments and results in the float registers, arithmetic,
  comparisons (a NaN compares false, except with <>), conversions, the
  places a float can live in. }

uses
  SysUtils;

const
  Half = 0.5;
  Big = 1.0E+18;

type
  TPoint = record
    X, Y: Float64;
  end;

  TAcc = class
    FSum: Float64;
    FCount: Int64;
    FItems: array of Float64;
    procedure Add(V: Float64);
    function Mean(): Float64;
    function Largest(): Float64;
  end;

function Bits(V: Float64): Int64;
var
  P: ^Int64;
begin
  P := Pointer(@V);
  Result := P^;
end;

function FromBits(B: Int64): Float64;
var
  P: ^Float64;
begin
  P := Pointer(@B);
  Result := P^;
end;

function Mix(A: Float64; N: Int64; B: Float64; M: Int64): Float64;
var
  T: Float64;
begin
  T := A * B + N;
  if T > 10.5 then
    T := T / 2.0
  else if T <= -1.0 then
    T := -T;
  Result := T - A + M;
end;

function Ratio(A, B: Int64): Float64;
begin
  Result := A / B;
end;

function Rounds(V: Float64): string;
begin
  Result := IntToStr(Trunc(V)) + ' ' + IntToStr(Round(V));
end;

function Cmp(A, B: Float64): string;
begin
  Result := '';
  if A = B then Result := Result + '=';
  if A <> B then Result := Result + '#';
  if A < B then Result := Result + '<';
  if A <= B then Result := Result + '{';
  if A > B then Result := Result + '>';
  if A >= B then Result := Result + '}';
end;

function CmpInt(A: Float64; N: Int64): Boolean;
begin
  Result := (A > N) and (N < A) and not (A = N);
end;

procedure Split(V: Float64; out AWhole: Float64; var AFrac: Float64);
begin
  AWhole := Trunc(V);
  AFrac := AFrac + (V - AWhole);
end;

function Many(A, B, C, D, E, F, G, H: Float64; I1, I2, I3, I4, I5, I6: Int64): Float64;
begin
  Result := A + B * 2 + C * 3 + D * 4 + E * 5 + F * 6 + G * 7 + H * 8 +
    I1 + I2 * 10 + I3 * 100 + I4 * 1000 + I5 * 10000 + I6 * 100000;
end;

function Norm(const P: TPoint): Float64;
begin
  Result := P.X * P.X + P.Y * P.Y;
end;

procedure Scale(var P: TPoint; K: Float64);
begin
  P.X := P.X * K;
  P.Y := P.Y * K - Half;
end;

function Rem(A, B: Float64): Float64;
begin
  Result := A mod B;
end;

function Neg(V: Float64): Float64;
begin
  Result := -V;
end;

function Count(N: Int64): Float64;
var
  I: Int64;
begin
  Result := 0;
  for I := 1 to N do
    Result := Result + 1.0 / I;
end;

procedure TAcc.Add(V: Float64);
begin
  FSum := FSum + V;
  FCount := FCount + 1;
  SetLength(FItems, FCount);
  FItems[FCount - 1] := V;
end;

function TAcc.Mean(): Float64;
begin
  if FCount = 0 then
    Result := 0.0
  else
    Result := FSum / FCount;
end;

function TAcc.Largest(): Float64;
var
  I: Int64;
begin
  Result := FItems[0];
  for I := 1 to FCount - 1 do
    if FItems[I] > Result then
      Result := FItems[I];
end;

var
  NaN, Inf, W, Fr: Float64;
  P: TPoint;
  A: TAcc;
begin
  WriteLn(Bits(1.0), ' ', Bits(-2.5), ' ', Bits(0.1), ' ', Bits(Big), ' ', Bits(Half));
  WriteLn(FloatToStr(FromBits(4611686018427387904)), ' ', FloatToStr(Mix(1.5, 3, 2.0, 7)), ' ',
    FloatToStr(Mix(4.0, 20, 2.5, -1)), ' ', FloatToStr(Mix(1.0, -9, 1.0, 0)));
  WriteLn(FloatToStr(Ratio(1, 3)), ' ', FloatToStr(Ratio(-7, 2)), ' ', Bits(Ratio(1, 3)));
  WriteLn(Rounds(2.5), ' ', Rounds(3.5), ' ', Rounds(-2.5), ' ', Rounds(-0.4), ' ', Rounds(1.0E+10));
  NaN := FromBits(9221120237041090560);
  Inf := FromBits(9218868437227405312);
  WriteLn(Cmp(1.0, 2.0), ' ', Cmp(2.0, 1.0), ' ', Cmp(3.0, 3.0), ' ', Cmp(NaN, 1.0), ' ',
    Cmp(1.0, NaN), ' ', Cmp(NaN, NaN), ' ', Cmp(Inf, 1.0), ' ', Cmp(0.0, -0.0));
  WriteLn(CmpInt(2.5, 2), ' ', CmpInt(2.0, 2), ' ', CmpInt(-1.0, 2));
  Fr := 0.25;
  Split(7.75, W, Fr);
  WriteLn(FloatToStr(W), ' ', FloatToStr(Fr));
  WriteLn(FloatToStr(Many(1, 2, 3, 4, 5, 6, 7, 8, 1, 2, 3, 4, 5, 6)));
  P.X := 3.0;
  P.Y := 4.0;
  WriteLn(FloatToStr(Norm(P)));
  Scale(P, 1.5);
  WriteLn(FloatToStr(P.X), ' ', FloatToStr(P.Y));
  WriteLn(FloatToStr(Rem(7.5, 2.0)), ' ', FloatToStr(Rem(-7.5, 2.0)));
  WriteLn(Bits(Neg(0.0)), ' ', Bits(Neg(-0.0)), ' ', Bits(Neg(NaN)), ' ', FloatToStr(Neg(1.25)));
  WriteLn(Bits(Count(100)), ' ', FloatToStr(Count(10)));
  A := TAcc.Create();
  WriteLn(FloatToStr(A.Mean()));
  A.Add(1.5);
  A.Add(-4.0);
  A.Add(10.25);
  WriteLn(FloatToStr(A.Mean()), ' ', FloatToStr(A.Largest()), ' ', Bits(A.FSum));
  A.Free();
end.
