program openarr2;
uses SysUtils;
type
  TH = class
    Name: string;
  end;
function Cnt(const Arr: array of string): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to High(Arr) do
    Result := Result + Length(Arr[I]);
end;
function Mk(N: Int64): string;
begin
  Result := 'm' + IntToStr(N);
end;
function Use(const A: string; H: TH; N: Int64): Int64;
var
  L: string;
begin
  L := A + 'x';
  Result := Cnt(['lit', A, L, H.Name, Mk(N), A + L, IntToStr(N)]);
end;
var
  H: TH;
  I, T: Int64;
begin
  H := TH.Create();
  H.Name := 'hh' + IntToStr(3);
  T := 0;
  for I := 1 to 50 do
    T := T + Use('a' + IntToStr(I), H, I);
  WriteLn(T);
  H.Free();
end.
