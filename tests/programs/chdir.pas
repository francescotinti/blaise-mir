program chdir;
{ SetCurrentDir as a statement and as a value, with a string made for it. }
uses
  SysUtils;
function Go(const D: string): Boolean;
begin
  Result := SetCurrentDir(D);
end;
procedure Into(const A, B: string);
begin
  SetCurrentDir(A + '/' + B);
end;
var
  Start: string;
begin
  Start := GetCurrentDir();
  WriteLn(Go('/usr'), ' ', GetCurrentDir());
  Into('/usr', 'lib');
  WriteLn(GetCurrentDir());
  WriteLn(Go('/no/such/place/' + IntToStr(42)), ' ', GetCurrentDir());
  if SetCurrentDir(Start) then
    WriteLn(GetCurrentDir() = Start);
end.
