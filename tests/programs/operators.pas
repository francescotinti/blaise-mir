program operators;
{ Operators a record declares: each is a routine upstream names after the
  operator, and an expression that uses one is a call to it. }
uses
  SysUtils;
type
  TPointF = record
    X, Y: Float32;
    class operator Add(const A, B: TPointF): TPointF;
    class operator Subtract(const A, B: TPointF): TPointF;
    class operator Negative(const A: TPointF): TPointF;
    class operator Equal(const A, B: TPointF): Boolean;
    class operator NotEqual(const A, B: TPointF): Boolean;
    class operator Multiply(const A: TPointF; F: Float32): TPointF;
  end;
  TPos = record
    Line, Col: Int;
    class operator LessThan(const A, B: TPos): Boolean;
    class operator GreaterThan(const A, B: TPos): Boolean;
    class operator Equal(const A, B: TPos): Boolean;
  end;
  TName = record
    First, Last: string;
    class operator Add(const A, B: TName): TName;
    class operator Equal(const A, B: TName): Boolean;
  end;

class operator TPointF.Add(const A, B: TPointF): TPointF;
begin
  Result.X := A.X + B.X;
  Result.Y := A.Y + B.Y;
end;
class operator TPointF.Subtract(const A, B: TPointF): TPointF;
begin
  Result.X := A.X - B.X;
  Result.Y := A.Y - B.Y;
end;
class operator TPointF.Negative(const A: TPointF): TPointF;
begin
  Result.X := -A.X;
  Result.Y := -A.Y;
end;
class operator TPointF.Equal(const A, B: TPointF): Boolean;
begin
  Result := (A.X = B.X) and (A.Y = B.Y);
end;
class operator TPointF.NotEqual(const A, B: TPointF): Boolean;
begin
  Result := not (A = B);
end;
class operator TPointF.Multiply(const A: TPointF; F: Float32): TPointF;
begin
  Result.X := A.X * F;
  Result.Y := A.Y * F;
end;
class operator TPos.LessThan(const A, B: TPos): Boolean;
begin
  Result := (A.Line < B.Line) or ((A.Line = B.Line) and (A.Col < B.Col));
end;
class operator TPos.GreaterThan(const A, B: TPos): Boolean;
begin
  Result := B < A;
end;
class operator TPos.Equal(const A, B: TPos): Boolean;
begin
  Result := (A.Line = B.Line) and (A.Col = B.Col);
end;
class operator TName.Add(const A, B: TName): TName;
begin
  Result.First := A.First + '-' + B.First;
  Result.Last := A.Last + '-' + B.Last;
end;
class operator TName.Equal(const A, B: TName): Boolean;
begin
  Result := (A.First = B.First) and (A.Last = B.Last);
end;

function Pt(X, Y: Float32): TPointF;
begin
  Result.X := X;
  Result.Y := Y;
end;
function Pos(L, C: Int): TPos;
begin
  Result.Line := L;
  Result.Col := C;
end;
function Nm(const F, L: string): TName;
begin
  Result.First := F;
  Result.Last := L;
end;
function Mid(const A, B: TPointF): TPointF;
begin
  Result := (A + B) * 0.5;
end;

var
  P, Q, R: TPointF;
  A, B: TPos;
  N, M: TName;
begin
  P := Pt(1.0, 2.0);
  Q := Pt(10.0, 20.0);
  R := P + Q;
  WriteLn(FloatToStr(R.X), ' ', FloatToStr(R.Y));
  R := Q - P - P;
  WriteLn(FloatToStr(R.X), ' ', FloatToStr(R.Y));
  R := -P;
  WriteLn(FloatToStr(R.X), ' ', FloatToStr(R.Y));
  R := Mid(P, Q);
  WriteLn(FloatToStr(R.X), ' ', FloatToStr(R.Y));
  WriteLn(P = Q, ' ', P <> Q, ' ', P = Pt(1.0, 2.0), ' ', (P + Q) = (Q + P));
  A := Pos(3, 4);
  B := Pos(3, 9);
  WriteLn(A < B, ' ', A > B, ' ', A = B, ' ', Pos(1, 1) < A);
  if A < B then
    WriteLn('before');
  N := Nm('a', 'b');
  M := N + Nm('c' + IntToStr(1), 'd');
  WriteLn(M.First, ' ', M.Last, ' ', M = N, ' ', N = Nm('a', 'b'));
  M := M + M;
  WriteLn(M.First, ' ', M.Last);
end.
