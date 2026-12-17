program forinobj;
uses Classes, contnrs;
procedure Lists();
var
  O: TObjectList;
  X: TObject;
  N: Int64;
begin
  O := TObjectList.Create(True);
  O.Add(TObject.Create());
  O.Add(TObject.Create());
  N := 0;
  for X in O do
    if X <> nil then
      N := N + 1;
  WriteLn(N);
  O.Free();
end;
begin
  Lists();
end.
