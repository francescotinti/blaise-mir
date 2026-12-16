program closureparams;
uses SysUtils;
type
  TPred = reference to function(X: Int64): Boolean;
  TAct = reference to procedure(const S: string);
function Count(N: Int64; P: TPred): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to N - 1 do
    if P(I) then
      Result := Result + 1;
end;
procedure Each(N: Int64; const A: TAct);
var
  I: Int64;
begin
  for I := 0 to N - 1 do
    A(IntToStr(I));
end;
function Pass(N: Int64; P: TPred): Int64;
begin
  Result := Count(N, P) + Count(N + 1, P);
end;
var
  T: Int64;
begin
  T := Pass(10, function(X: Int64): Boolean begin Result := X mod 3 = 0; end);
  WriteLn(T);
  Each(3, procedure(const S: string) begin WriteLn('s', S); end);
end.
