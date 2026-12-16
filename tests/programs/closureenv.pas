program closureenv;
uses SysUtils, Generics.Collections;
type
  TAct = reference to procedure(X: Int64);
  TFn = reference to function(X: Int64): Int64;
procedure Each(N: Int64; A: TAct);
var
  I: Int64;
begin
  for I := 1 to N do
    A(I);
end;
function Sum(N: Int64; const Tag: string): string;
var
  Tot: Int64;
  Log: string;
begin
  Tot := 0;
  Log := Tag;
  Each(N, procedure(X: Int64)
    begin
      Tot := Tot + X;
      Log := Log + IntToStr(X) + Tag;
    end);
  Result := Log + '=' + IntToStr(Tot);
end;
function Adder(K: Int64): TFn;
begin
  Result := function(X: Int64): Int64
    begin
      Result := X + K;
    end;
end;
var
  F: TFn;
begin
  WriteLn(Sum(4, '-'));
  F := Adder(10);
  WriteLn(F(5));
end.
