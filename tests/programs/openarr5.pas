program openarr5;
uses SysUtils, Generics.Collections;
type
  TItem = class
    N: Int64;
    constructor Create(AN: Int64);
  end;
constructor TItem.Create(AN: Int64);
begin
  N := AN;
end;
function Sum(const A: array of TItem): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to High(A) do
    Result := Result + A[I].N;
end;
function Fwd(const A: array of TItem): Int64;
begin
  Result := Sum(A) * 2;
end;
var
  D: array of TItem;
  L: TList<TItem>;
  I: Int64;
begin
  SetLength(D, 3);
  for I := 0 to 2 do
    D[I] := TItem.Create(I + 5);
  WriteLn(Sum(D), ' ', Fwd(D));
  L := TList<TItem>.From(D);
  WriteLn(L.Count, ' ', L[2].N);
  L.Free();
end.
