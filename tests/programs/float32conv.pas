program float32conv;
uses SysUtils;
type
  TV = record
    X, Y: Float32;
  end;
  TC = class
    FS: Float32;
    procedure SetIt(D: Float64; I: Int32);
  end;
procedure TC.SetIt(D: Float64; I: Int32);
begin
  FS := D;
  FS := FS + I;
end;
function Mk(D: Float64): Float32;
var
  S: Float32;
begin
  S := D;
  S := S * 2;
  Result := S + 1.5;
end;
function FromInt(I: Int64): Float32;
begin
  Result := I;
end;
function Lit(): Float32;
var
  S: Float32;
begin
  S := 0.25;
  Result := S;
end;
procedure Take(S: Float32);
begin
  WriteLn(FloatToStr(S));
end;
var
  C: TC;
begin
  WriteLn(FloatToStr(Mk(1.25)));
  WriteLn(FloatToStr(FromInt(7)));
  WriteLn(FloatToStr(Lit()));
  Take(3.5);
  Take(Mk(2.0));
  C := TC.Create();
  C.SetIt(0.5, 3);
  WriteLn(FloatToStr(C.FS));
  C.Free();
end.
