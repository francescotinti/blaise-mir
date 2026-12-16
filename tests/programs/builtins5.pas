program builtins5;
uses SysUtils;
var
  GCount: Int64;
function Find(const S: string; N: Int64): Int64;
var
  P: Int64;
begin
  Result := 0;
  P := PosEx(',', S, 0);
  while P >= 0 do
  begin
    Result := Result * 10 + P;
    P := PosEx(',', S + IntToStr(N), P + 1);
  end;
  Result := Result + PosEx(IntToStr(N), 'x' + S, N mod 3);
  GCount := GCount + 1;
end;
function Tmp(N: Int64): string;
begin
  Result := GetTempDir() + '/' + Int64ToStr(N * 1000000007);
end;
var
  I, T: Int64;
begin
  T := 0;
  for I := 1 to 30 do
    T := T + Find('a,b' + IntToStr(I) + ',c,,d', I) + Length(Tmp(I));
  WriteLn(T, ' ', GCount, ' ', Length(GetTempDir()) > 0);
end.
