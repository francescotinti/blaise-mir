program StrOps;

{ Concatenation and the string routines of the runtime. }

uses
  SysUtils, Classes;

type
  TNamed = class
  public
    FName: string;
    FParts: TStringList;
    function Title: string;
    function Describe(N: Int): string;
    procedure Append(const S: string);
    function Joined: string;
  end;

function Up(const S: string): string;
begin
  Result := S;
end;

function Take(S: string): Int;
begin
  Result := Length(S);
end;

function TNamed.Title: string;
begin
  Result := '<' + FName + '>';
end;

function TNamed.Describe(N: Int): string;
begin
  Result := Title() + ' #' + IntToStr(N) + ' ' + IntToStr(Length(FName));
end;

procedure TNamed.Append(const S: string);
begin
  FName := FName + S;
  FParts.Add(S + '!');
end;

function TNamed.Joined: string;
var
  I: Int;
begin
  for I := 0 to FParts.Count - 1 do
  begin
    if I > 0 then
      Result := Result + ', ';
    Result := Result + FParts.Strings[I];
  end;
end;

function Three(const A, B, C: string): string;
begin
  Result := A + B + C;
end;

function Lengths(const A, B: string): Int;
begin
  Result := Take(A + B) * 100 + Length(A + B) + Length(Up(A) + Up(B));
end;

function Equal(const A, B, C: string): Boolean;
begin
  Result := (A + B) = C;
end;

function Same(const A, B: string): Boolean;
begin
  Result := SameText(A, B) and SameText(Up(A), LowerCase(B)) and not SameText(A + 'x', B);
end;

function Cases(const S: string): string;
begin
  Result := UpperCase(S) + '/' + LowerCase(S) + '/[' + Trim('  ' + S + ' ') + ']';
end;

function Where(const Needle, Hay: string): Int;
begin
  Result := Pos(Needle, Hay) * 10 + Pos(Needle, Hay + Needle);
end;

function Middle(const S: string; A, N: Int): string;
begin
  Result := Copy(S, A, N) + '|' + Copy(Up(S), 0, 1) + '|' + Copy(S + S, Length(S), 2);
end;

function Numbers(A: Int32; B: Int64; C: UInt32; D: UInt64; E: Byte): string;
begin
  Result := IntToStr(A) + ' ' + IntToStr(B) + ' ' + IntToStr(C) + ' ' + IntToStr(D) + ' ' +
    IntToStr(E) + ' ' + IntToStr(A + B);
end;

function Parse(const S: string): Int;
begin
  Result := StrToInt(S) + StrToInt('-' + S) * 2 + StrToInt64(S + '000000000000');
end;

function Letters(N: Int): string;
var
  I: Int;
begin
  for I := 0 to N - 1 do
    Result := Result + Chr(65 + I);
end;

function Loop(N: Int): string;
var
  S: string;
begin
  S := 'x';
  while Length(S) < N do
    S := S + S;
  Result := S;
end;

procedure Fail(const What: string; N: Int);
begin
  raise Exception.Create(What + ' failed at ' + IntToStr(N));
end;

var
  T: TNamed;

begin
  T := TNamed.Create();
  T.FParts := TStringList.Create();
  T.FName := 'n';
  WriteLn(T.Title(), ' ', T.Describe(7));
  T.Append('ame');
  T.Append('d');
  WriteLn(T.FName, ' ', T.Joined(), ' ', T.Describe(-3));
  WriteLn(Three('a', '', 'c'), ' ', Lengths('ab', 'cde'), ' ', Equal('a', 'b', 'ab'), ' ', Equal('a', 'b', 'ba'));
  WriteLn(Same('Abc', 'aBC'), ' ', Same('abc', 'abd'));
  WriteLn(Cases('MiXed'));
  WriteLn(Where('lo', 'hello'), ' ', Where('zz', 'hello'));
  WriteLn(Middle('abcdef', 2, 3));
  WriteLn(Numbers(-5, 5000000000, 4000000000, 18000000000000000000, 255));
  WriteLn(Parse('12'));
  WriteLn(Letters(5), ' ', Loop(5), ' ', Length(Loop(1000)));
  try
    Fail('step', 3);
  except
    on E: Exception do
      WriteLn(E.Message);
  end;
  try
    WriteLn(Parse('x1'));
  except
    on E: Exception do
      WriteLn('bad number');
  end;
end.
