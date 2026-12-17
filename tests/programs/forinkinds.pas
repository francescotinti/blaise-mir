program forinkinds;
uses Generics.Collections;
type
  TBack = (bkA, bkB, bkC);
  TM = record
    Value: string;
    Pos: Int64;
  end;
const
  AllBacks: array[0..2] of TBack = (bkA, bkC, bkB);
  Nums: array[0..3] of Int64 = (5, 7, 11, 13);
function Mk(const S: string; P: Int64): TM;
begin
  Result.Value := S + IntToStr(P);
  Result.Pos := P;
end;
procedure Consts();
var
  B: TBack;
  N, Sum: Int64;
begin
  Sum := 0;
  for B in AllBacks do
    Sum := Sum * 4 + Ord(B);
  for N in Nums do
  begin
    if N = 11 then
      Continue;
    Sum := Sum + N;
  end;
  WriteLn(Sum);
end;
procedure Recs();
var
  L: TList<TM>;
  M: TM;
  J: string;
begin
  L := TList<TM>.Create();
  try
    L.Add(Mk('a', 1));
    L.Add(Mk('b', 2));
    L.Add(Mk('c', 3));
    J := '';
    for M in L do
    begin
      if M.Pos = 2 then
        Continue;
      J := J + M.Value + ';';
    end;
    WriteLn(J);
  finally
    L.Free();
  end;
end;
procedure Locals();
var
  A: array[0..2] of Int64;
  D: array of string;
  X: Int64;
  S, J: string;
begin
  A[0] := 3; A[1] := 4; A[2] := 5;
  X := 0;
  for X in A do
    J := J + IntToStr(X);
  SetLength(D, 2);
  D[0] := 'p' + J;
  D[1] := 'q' + J;
  for S in D do
    J := J + S;
  WriteLn(J);
end;
begin
  Consts();
  Recs();
  Locals();
end.
