program genrecs;
uses SysUtils, Generics.Collections;
type
  TEnt = record
    Name: string;
    Size: Int64;
    Tag: Int32;
  end;
function Mk(const AName: string; ASize: Int64): TEnt;
begin
  Result.Name := AName;
  Result.Size := ASize;
  Result.Tag := 3;
end;
var
  L, W: TList<TEnt>;
  E: TEnt;
  I, Tot: Int64;
begin
  L := TList<TEnt>.Create();
  for I := 1 to 40 do
    L.Add(Mk('n' + IntToStr(I), I * 10));
  E := L[3];
  E.Name := E.Name + 'x';
  L[5] := E;
  L.Insert(0, Mk('first', 1));
  L.Delete(2);
  Tot := 0;
  for E in L do
    Tot := Tot + E.Size + Length(E.Name);
  WriteLn(L.Count, ' ', Tot, ' ', L[0].Name, ' ', L[6].Name);
  W := L.Where(function(X: TEnt): Boolean begin Result := X.Size > 200; end);
  WriteLn(W.Count, ' ', W[0].Name);
  L.ForEach(procedure(X: TEnt) begin Tot := Tot + X.Tag; end);
  WriteLn(Tot);
  L.Clear();
  WriteLn(L.Count);
  W.Free();
  L.Free();
end.
