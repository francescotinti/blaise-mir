program ownstrings;
uses SysUtils;
const
  Greeting = 'ciao "mondo" \ fine';
  Tab = 'a'#9'b'#10'c';
  Empty = '';
var
  S: string;
function Pick(N: Int64): string;
begin
  case N of
    0: Result := 'zero';
    1: Result := 'uno è più';
    2: Result := Greeting;
  else
    Result := '';
  end;
end;
begin
  S := Pick(1) + Pick(0) + 'zero' + Empty;
  WriteLn(S, ' ', Length(S));
  WriteLn(Greeting, '|', Tab, '|', Length(Tab), '|', Length(Empty));
  WriteLn(Pick(2) = Greeting, ' ', Pick(3) = '', ' ', 'zero' = Pick(0));
  WriteLn('àèìòù €', ' ', Length('àèìòù €'));
end.
