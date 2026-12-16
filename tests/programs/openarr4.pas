program openarr4;
uses SysUtils;
function Say(const S: string): string;
begin
  WriteLn('eval ', S);
  Result := S + '!';
end;
function Three(const A: string; const L: array of string; const B: string): Int64;
begin
  Result := Length(A) + Length(L[0]) + Length(L[1]) + Length(B);
end;
begin
  WriteLn(Three(Say('first'), [Say('e0'), Say('e1')], Say('last')));
end.
