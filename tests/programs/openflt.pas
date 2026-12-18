program openflt;
{ Open arrays of 32-bit floats and of records, written at the call, beside
  float parameters; what is evaluated when. }
type
  TPointF = record
    X, Y: Float32;
  end;
  TBig = record
    A, B, C: Int;
  end;
function PointF(AX, AY: Float32): TPointF;
begin
  Result.X := AX;
  Result.Y := AY;
end;
function Sum(const APoints: array of Float32): Float64;
var
  I: Int;
begin
  Result := 0;
  for I := 0 to High(APoints) do
    Result := Result + APoints[I];
end;
procedure Stroke(const AColour: string; AWidth: Float32; AClosed: Boolean; const APoints: array of Float32);
var
  I: Int;
  T: Float64;
begin
  T := AWidth;
  for I := 0 to Length(APoints) - 1 do
    T := T + APoints[I];
  WriteLn(AColour, ' ', AClosed, ' ', Trunc(T * 100), ' ', Length(APoints));
end;
function Scale(const AValues: array of Float64; AFactor: Float64; AN: Int): Float64;
var
  I: Int;
begin
  Result := AN;
  for I := 0 to High(AValues) do
    Result := Result + AValues[I] * AFactor;
end;
procedure Polygon(const APoints: array of TPointF);
var
  I: Int;
  S: Float64;
begin
  S := 0;
  for I := 0 to High(APoints) do
    S := S + APoints[I].X * 10 + APoints[I].Y;
  WriteLn('polygon ', Length(APoints), ' ', Trunc(S));
end;
procedure Bigs(const AItems: array of TBig; AScale: Float64);
var
  I, S: Int;
begin
  S := 0;
  for I := 0 to High(AItems) do
    S := S + AItems[I].A + AItems[I].B * 10 + AItems[I].C * 100;
  WriteLn('bigs ', S, ' ', Trunc(AScale * 2));
end;
procedure Forward(const APoints: array of Float32; AWidth: Float32);
begin
  Stroke('fwd', AWidth, True, APoints);
  WriteLn(Trunc(Sum(APoints) * 10));
end;
function Say(const AWhat: string; AValue: Float32): Float32;
begin
  WriteLn('say ', AWhat);
  Result := AValue;
end;
function Name(const AWhat: string): string;
begin
  WriteLn('name ', AWhat);
  Result := AWhat;
end;
function Pt(const AWhat: string; AX, AY: Float32): TPointF;
begin
  WriteLn('pt ', AWhat);
  Result.X := AX;
  Result.Y := AY;
end;
procedure Mixed(AWidth: Float32; const APoints: array of TPointF; const AName: string; AScale: Float64);
begin
  WriteLn('mixed ', AName, ' ', Length(APoints), ' ', Trunc(AWidth * 10), ' ', Trunc(AScale * 10),
    ' ', Trunc(APoints[High(APoints)].Y));
end;
var
  W: Float32;
  P: TPointF;
  B1, B2: TBig;
  D: array of Float32;
begin
  W := 1.5;
  WriteLn(Trunc(Sum([1.5, 2.5, W]) * 10));
  Stroke('red', 2.0, False, [0.5, W, 3]);
  Stroke('none', W, True, []);
  WriteLn(Trunc(Scale([1.0, 2.0, 3.5], 2.0, 7) * 10));
  P := PointF(4, 5);
  Polygon([PointF(1, 2), P, PointF(W, 0.5)]);
  B1.A := 1; B1.B := 2; B1.C := 3;
  B2.A := 4; B2.B := 5; B2.C := 6;
  Bigs([B1, B2], 1.5);
  Forward([1, 2, 3.25], 0.25);
  { the order things are evaluated in }
  Stroke(Name('first'), Say('width', 2), False, [Say('a', 1), Say('b', 2)]);
  Mixed(Say('w', 1.5), [Pt('p1', 1, 2), Pt('p2', 3, 4)], Name('n'), Say('s', 2.5));
  SetLength(D, 2);
  D[0] := 7.5;
  D[1] := 0.5;
  Stroke('dyn', 1, False, D);
end.
