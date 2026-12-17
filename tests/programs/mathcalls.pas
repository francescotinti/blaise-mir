program mathcalls;
uses SysUtils, Math;
type
  TW = class
    N: Int64;
    function Twice(): Int64;
  end;
threadvar
  GTL: TW;
  GName: string;
function TW.Twice(): Int64;
begin
  Result := N * 2;
end;
function Use(): Int64;
begin
  Result := GTL.Twice() + GTL.N;
end;
procedure Name(const S: string);
begin
  GName := S + '!';
end;
function NameLen(): Int64;
begin
  Result := Length(GName);
end;
function Curve(X: Float64): Float64;
begin
  Result := Sqrt(-2.0 * Ln(X)) * Cos(2.0 * Pi * X) + Sin(X) + Exp(X) + Abs(X - 3.0);
end;
begin
  GTL := TW.Create();
  GTL.N := 21;
  WriteLn(Use());
  Name('abc');
  WriteLn(NameLen(), ' ', GName);
  WriteLn(FloatToStr(Curve(0.25)));
  GTL := nil;
end.
