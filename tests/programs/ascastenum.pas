program ascastenum;
uses SysUtils, Generics.Collections;
type
  TBase = class
    N: Int64;
  end;
  TKid = class(TBase)
    M: Int64;
  end;
  THold = class
    Def: TBase;
  end;
function AsKid(H: THold): TKid;
begin
  Result := H.Def as TKid;
end;
function KidM(B: TBase): Int64;
begin
  Result := (B as TKid).M + 1;
end;
function Joined(L: TList<string>): string;
var
  S: string;
begin
  Result := '';
  for S in L do
    Result := Result + S + '.';
end;
function Total(L: TList<Int64>): Int64;
var
  V: Int64;
begin
  Result := 0;
  for V in L do
  begin
    if V = 3 then
      Continue;
    Result := Result + V;
  end;
end;
function MakeList(N: Int64): TList<Int64>;
var
  I: Int64;
begin
  Result := TList<Int64>.Create();
  for I := 1 to N do
    Result.Add(I * I);
end;
function FirstOver(N, ALimit: Int64): Int64;
var
  V: Int64;
begin
  Result := -1;
  for V in MakeList(N) do
    if V > ALimit then
    begin
      Result := V;
      Break;
    end;
end;
function Twice(N: Int64): Int64;
var
  V: Int64;
  D: TDictionary<string, Int64>;
  K: string;
begin
  Result := 0;
  for V in MakeList(N) do
    Result := Result + V;
  for V in MakeList(N + 1) do
  begin
    if V = 4 then
      Exit(Result * 100 + V);
    Result := Result + 1;
  end;
  D := TDictionary<string, Int64>.Create();
  D.Add('k' + IntToStr(N), N);
  for K in D.Keys() do
    Result := Result + Length(K) + D[K];
  D.Free();
end;
var
  H: THold;
  K: TKid;
  L: TList<string>;
  N: TList<Int64>;
begin
  H := THold.Create();
  K := TKid.Create();
  K.M := 6;
  H.Def := K;
  WriteLn(AsKid(H).M, ' ', KidM(K));
  H.Def := TBase.Create();
  try
    WriteLn(KidM(H.Def));
  except
    on E: Exception do
      WriteLn('bad cast: ', E.ClassName);
  end;
  H.Free();
  L := TList<string>.Create();
  L.Add('a' + IntToStr(1));
  L.Add('b');
  WriteLn(Joined(L));
  L.Free();
  N := TList<Int64>.Create();
  N.Add(2);
  N.Add(3);
  N.Add(4);
  WriteLn(Total(N));
  N.Free();
  WriteLn(FirstOver(5, 10), ' ', FirstOver(2, 10));
  WriteLn(Twice(3), ' ', Twice(0));
end.
