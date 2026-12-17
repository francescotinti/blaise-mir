{ A string a call returned, or one just built, taken as a bare address: it
  is never given back, as upstream never gives it back. }
program strpointers;
function Mk(I: Int32): string;
begin
  Result := 'n' + IntToStr(I);
end;
function A1(I: Int32): Pointer;
begin
  Result := Pointer(Mk(I));
end;
function A2(const X, Y: string): Pointer;
begin
  Result := Pointer(X + Y);
end;
procedure A3(I: Int32);
var
  P: Pointer;
begin
  P := Pointer(Mk(I));
  if P = nil then WriteLn('nil');
end;
function A4(I: Int32): Boolean;
begin
  Result := Pointer(Mk(I)) <> nil;
end;
begin
  A3(1);
  WriteLn(A1(2) <> nil, A2('a', 'b') <> nil, A4(3));
end.
