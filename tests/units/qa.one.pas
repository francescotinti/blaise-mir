unit qa.one;
{ The same names as qa.two exports: each unit's own arrays. }
interface
var
  Nums: array[0..3] of Int;
  Names: array[0..3] of string;
  Dyn: array of Int;
  Words: array of string;
procedure Fill(ACount: Int);
function Sum(): Int;
implementation
procedure Fill(ACount: Int);
var
  I: Int;
begin
  SetLength(Dyn, ACount);
  SetLength(Words, ACount);
  for I := 0 to ACount - 1 do
  begin
    Dyn[I] := I;
    Words[I] := 'one' + IntToStr(I);
  end;
end;
function Sum(): Int;
var
  I: Int;
begin
  Result := 0;
  for I := 0 to 3 do
    Result := Result + Nums[I];
  for I := 0 to High(Dyn) do
    Result := Result + Dyn[I];
end;
end.
