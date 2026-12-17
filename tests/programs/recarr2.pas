program recarr2;
type
  TTok = record
    Kind: Int64;
    Value: string;
    Line: Int64;
  end;
  TKey = record
    N, E: string;
  end;
  TLimbs = array of UInt32;
  TSrc = class
    FPos: Int64;
    function Next(): TTok;
  end;
function TSrc.Next(): TTok;
begin
  Result.Kind := FPos;
  Result.Value := 'v' + IntToStr(FPos);
  Result.Line := 1;
  FPos := FPos + 1;
end;
procedure ReadKeys(var AKeys: array of TKey; out ACount: Int64);
var
  I: Int64;
begin
  ACount := 0;
  for I := 0 to High(AKeys) do
  begin
    AKeys[I].N := 'n' + IntToStr(I);
    AKeys[I].E := 'e' + IntToStr(I);
    ACount := ACount + 1;
  end;
end;
function Show(const K: TKey): string;
begin
  Result := K.N + '/' + K.E;
end;
procedure Toks(S: TSrc);
var
  t: array[0..3] of TTok;
  i: Int64;
begin
  for i := 0 to 3 do
    t[i] := S.Next();
  WriteLn(t[0].Kind, ' ', t[2].Value, ' ', t[3].Value, ' ', t[1].Line);
end;
procedure Keys();
var
  Ks: array[0..1] of TKey;
  N: Int64;
  Bad: TKey;
begin
  ReadKeys(Ks, N);
  WriteLn(N, ' ', Show(Ks[0]), ' ', Show(Ks[1]));
  Bad := Ks[0];
  Bad.N := Ks[1].N + 'x';
  WriteLn(Show(Bad), ' ', Ks[0].N);
  Ks[1] := Bad;
  WriteLn(Show(Ks[1]));
end;
function Limbs(N: Int64): Int64;
var
  Table: array[0..15] of TLimbs;
  K, J: Int64;
begin
  for K := 0 to 15 do
    SetLength(Table[K], N);
  for J := 0 to N - 1 do
    Table[0][J] := J + 1;
  for K := 1 to 15 do
    for J := 0 to N - 1 do
      Table[K][J] := Table[K - 1][J] * 2;
  Result := 0;
  for K := 0 to 15 do
    Result := Result + Table[K][N - 1] + Length(Table[K]);
end;
var
  S: TSrc;
begin
  S := TSrc.Create();
  Toks(S);
  Toks(S);
  S.Free();
  Keys();
  WriteLn(Limbs(3));
end.
