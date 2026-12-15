program Chars;

{ S[I] and X in [literal set] through the IR. }

uses
  SysUtils;

type
  TKind = (kNone, kWord, kNumber, kSpace, kOther, kEnd);

  TScan = class
  public
    FText: string;
    FPos: Int;
    function Peek: Int;
    function Next: Int;
    function Text: string;
    function KindAt(I: Int): TKind;
  end;

function TScan.Peek: Int;
begin
  if FPos >= Length(FText) then
    Exit(-1);
  Result := FText[FPos];
end;

function TScan.Next: Int;
begin
  Inc(FPos);
  Result := FPos - 1;
end;

function TScan.Text: string;
begin
  Result := FText + '';
end;

function TScan.KindAt(I: Int): TKind;
begin
  if I >= Length(FText) then
    Exit(kEnd);
  if FText[I] in [65..90, 97..122] then
    Result := kWord
  else if (FText[I] >= 48) and (FText[I] <= 57) then
    Result := kNumber
  else if FText[I] = ' ' then
    Result := kSpace
  else
    Result := kOther;
end;

function IsWordy(K: TKind): Boolean;
begin
  Result := K in [kWord, kNumber];
end;

function IsEdge(K: TKind): Boolean;
begin
  Result := not (K in [kWord, kNumber, kSpace, kOther]);
end;

function Small(N: Int): Boolean;
begin
  Result := N in [0, 2, 3, 31];
end;

function Wide(N: Int64): Boolean;
begin
  Result := N in [1, 40, 63];
end;

function Narrow(N: Int8): Boolean;
begin
  Result := N in [1, 5];
end;

function CountWordy(const S: string): Int;
var
  Sc: TScan;
  I: Int;
begin
  Sc := TScan.Create();
  Sc.FText := S;
  for I := 0 to Length(S) - 1 do
    if IsWordy(Sc.KindAt(I)) then
      Inc(Result);
  Sc.Free();
end;

function Among(C, A, B: Int): Boolean;
begin
  Result := C in [A, B, 200, A + B];
end;

function Sum(const S: string): Int;
var
  I: Int;
begin
  for I := 0 to Length(S) - 1 do
    Result := Result + S[I];
end;

{ the index runs code: the string is read after it, or kept alive }
function Walk(ASc: TScan): Int;
begin
  Result := ASc.FText[ASc.Next()] * 1000 + ASc.Text()[ASc.Next()] + (ASc.FText + 'z')[ASc.Next()];
end;

function Probe(const S: string; I: Int): Int;
begin
  try
    Result := S[I];
  except
    on E: Exception do
      Result := -1;
  end;
end;

function Hex(const S: string): Int;
var
  I, C: Int;
begin
  for I := 0 to Length(S) - 1 do
  begin
    C := S[I];
    if C in [48..57] then
      Result := Result * 16 + C - 48
    else if (C - 97) in [0..5] then
      Result := Result * 16 + C - 87
    else
      Exit(-1);
  end;
end;

var
  Sc: TScan;
  I: Int;

begin
  WriteLn(CountWordy('ab 12, c!'), ' ', Sum('AB'), ' ', Hex('1f0a'), ' ', Hex('1g'));
  for I := -2 to 66 do
    if Small(I) or Wide(I) then
      Write(I, ' ');
  WriteLn();
  WriteLn(Narrow(5), Narrow(-5), Narrow(1), Narrow(127), Narrow(-128));
  WriteLn(IsWordy(kWord), IsWordy(kEnd), IsEdge(kEnd), IsEdge(kNone), IsEdge(kOther));
  Sc := TScan.Create();
  Sc.FText := 'abcdef';
  WriteLn(Walk(Sc), ' ', Sc.Peek());
  WriteLn(Among(7, 7, 1), Among(8, 7, 1), Among(9, 7, 1), Among(200, 0, 0), Among(256, 0, 0),
    Among(-1, 1, 2), Among(100000, 1, 2));
  WriteLn(Probe('abc', 2), ' ', Probe('abc', 3), ' ', Probe('abc', -1), ' ', Probe('', 0));
  Sc.Free();
end.
