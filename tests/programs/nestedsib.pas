program nestedsib;
uses SysUtils;
type
  TW = class
    FBase: Int64;
    function Work(var ACount: Int64; const APre: string): string;
  end;
function TW.Work(var ACount: Int64; const APre: string): string;
var
  L: string;
  N: Int64;

  procedure AddDir(const D: string);
  begin
    L := L + APre + D + ';';
    ACount := ACount + FBase;
    N := N + 1;
  end;

  procedure AddList(const S: string; Depth: Int64);
  begin
    AddDir(S);
    if Depth > 0 then
      AddList(S + IntToStr(Depth), Depth - 1);
  end;

begin
  L := '';
  N := 0;
  AddList('a', 2);
  AddDir('z');
  Result := L + IntToStr(N);
end;
var
  W: TW;
  C, I: Int64;
begin
  W := TW.Create();
  W.FBase := 3;
  C := 0;
  for I := 1 to 20 do
    WriteLn(W.Work(C, '/p' + IntToStr(I)), ' ', C);
  W.Free();
end.
