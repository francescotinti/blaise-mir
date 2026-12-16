program smallsets;
uses SysUtils;
type
  TOpt = (oA, oB, oC, oD);
  TOpts = set of TOpt;
  TW = class
    FO: TOpts;
    procedure Put(AO: TOpts);
    function Has(X: TOpt): Boolean;
  end;
procedure TW.Put(AO: TOpts);
begin
  FO := AO + [oD];
end;
function TW.Has(X: TOpt): Boolean;
begin
  Result := X in FO;
end;
function Count(AO: TOpts): Int64;
var
  L: TOpts;
  X: TOpt;
begin
  Result := 0;
  L := AO;
  if oA in L then
    Result := Result + 1;
  L := L - [oA];
  L := L + [oC];
  if L = [oC] then
    Result := Result + 10;
  if L <> [] then
    Result := Result + 100;
  for X := oA to oD do
    if X in L then
      Result := Result + 1000;
  L := L * [oB, oC];
  if oC in L then
    Result := Result + 10000;
  Include(L, oB);
  Exclude(L, oC);
  if L = [oB] then
    Result := Result + 100000;
end;
function Make(B: Boolean): TOpts;
begin
  Result := [oA];
  if B then
    Result := [oA, oB];
end;
var
  W: TW;
begin
  WriteLn(Count([oA]), ' ', Count([oB, oD]), ' ', Count(Make(True)), ' ', Count([]));
  W := TW.Create();
  W.Put(Make(False));
  WriteLn(W.Has(oA), ' ', W.Has(oB), ' ', W.Has(oD));
  W.Free();
end.
