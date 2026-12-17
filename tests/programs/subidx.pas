program subidx;
uses SysUtils;
function One(): Int;
begin
  Result := 1;
end;
function Pick(const S: string; N: Int): Int;
var
  I: Int;
begin
  Result := 0;
  for I := 1 to N do
    Result := Result + Ord((S + 'z')[One()]);
end;
begin
  WriteLn(Pick('abc', 5));
end.
