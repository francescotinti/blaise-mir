program recjump;
uses SysUtils;
type
  TRec = record
    Name: string;
    N: Int;
  end;
function Make(N: Int): TRec;
begin
  Result.Name := 'r' + IntToStr(N);
  Result.N := N;
end;
function Find(Limit: Int): Int;
var
  I: Int;
begin
  Result := -1;
  for I := 0 to Limit do
    if Make(I).Name = 'r3' then
    begin
      Result := I;
      Break;
    end;
end;
function Leave(Limit: Int): Int;
begin
  Result := 0;
  if Make(Limit).Name = 'r5' then
    Exit;
  Result := 1;
end;
begin
  WriteLn(Find(6));
  WriteLn(Leave(5), Leave(4));
end.
