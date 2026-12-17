program charcalls;
uses SysUtils;
type
  TScan = class
    FText: string;
    FPos: Int;
    function Next(): Int;
    function Bump(): Int;
  end;
  TRec = record
    Text: string;
  end;
function TScan.Next(): Int;
begin
  Result := FPos;
  FPos := FPos + 1;
end;
function TScan.Bump(): Int;
begin
  FText := FText + '!';
  Result := Length(FText) - 1;
end;
function MkScan(const S: string): TScan;
begin
  Result := TScan.Create();
  Result.FText := S + '.';
end;
function Walk(ASc: TScan): Int;
begin
  Result := ASc.FText[ASc.Next()] * 1000 + ASc.FText[ASc.Next()];
end;
function Own(const S: string): Int;
begin
  Result := MkScan(S).FText[Length(S)];
end;
function Fails(ASc: TScan): Int;
begin
  try
    Result := ASc.FText[ASc.Next() + 100];
  except
    on E: Exception do
      Result := -1;
  end;
end;
var
  Sc: TScan;
begin
  Sc := TScan.Create();
  Sc.FText := 'abcdef';
  WriteLn(Walk(Sc), ' ', Walk(Sc), ' ', Own('xy'), ' ', Fails(Sc));
  Sc.Free();
end.
