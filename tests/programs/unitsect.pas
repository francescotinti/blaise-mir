program unitsect;
uses SysUtils, Classes;
type
  TG = class
    N: Int64;
  end;
var
  GName: string;
  GObj: TG;
  GList: array of string;
  GCount: Int64;
threadvar
  TName: string;
begin
  GName := 'g' + IntToStr(1);
  GObj := TG.Create();
  SetLength(GList, 2);
  GList[0] := GName + 'x';
  TName := GName + 't';
  GCount := Length(TName);
  WriteLn(GName, ' ', GCount);
end.
