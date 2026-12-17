program forinsets;
type
  TBack = (bkA, bkB, bkC, bkD);
  TBacks = set of TBack;
const
  AllBacks: TBacks = [bkA, bkC];
procedure Sets(const Extra: TBacks);
var
  B: TBack;
  L: TBacks;
  Sum: Int64;
begin
  Sum := 0;
  for B in AllBacks do
    Sum := Sum * 10 + Ord(B) + 1;
  L := Extra + [bkD];
  for B in L do
  begin
    if B = bkB then
      Continue;
    Sum := Sum * 10 + Ord(B) + 1;
  end;
  WriteLn(Sum);
end;
begin
  Sets([bkB, bkC]);
end.
