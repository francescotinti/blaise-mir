program casestr;
uses SysUtils;
type
  TBox = class
    Name: string;
    function Tag(): string;
  end;
function TBox.Tag(): string;
begin
  Result := Name + '!';
end;
function Kind(const S: string): Int;
begin
  case S of
    'alpha': Result := 1;
    'beta', 'gamma': Result := 2;
    '': Result := 3;
  else
    Result := 0;
  end;
end;
function Twice(const S: string): Int;
var
  T: string;
begin
  T := S;
  case T of
    'a': begin T := 'b'; Result := 10; end;
    'b': Result := 20;
  end;
  case T of
    'b': Result := Result + 1;
  end;
end;
function OfCall(B: TBox): Int;
begin
  case B.Tag() of
    'x!': Result := 1;
    'y!': Result := 2;
  else
    Result := -1;
  end;
end;
function OfConcat(const A, B: string): Int;
begin
  case A + B of
    'ab': Result := 1;
    'cd': Result := 2;
  else
    Result := -1;
  end;
end;
function OfField(B: TBox): string;
begin
  case B.Name of
    'x': Result := 'ics';
    'y': Result := 'ipsilon';
  else
    Result := '?' + B.Name;
  end;
end;
function OfLower(const S: string): Int;
begin
  case LowerCase(S) of
    'get': Result := 1;
    'post': Result := 2;
  else
    Result := 0;
  end;
end;
var
  B: TBox;
  L: string;
  I: Int;
begin
  WriteLn(Kind('alpha'), Kind('beta'), Kind('gamma'), Kind(''), Kind('delta'));
  WriteLn(Twice('a'), ' ', Twice('b'), ' ', Twice('c'));
  B := TBox.Create();
  B.Name := 'x';
  WriteLn(OfCall(B), ' ', OfField(B));
  B.Name := 'y';
  WriteLn(OfCall(B), ' ', OfField(B));
  B.Name := 'zeta';
  WriteLn(OfCall(B), ' ', OfField(B));
  WriteLn(OfConcat('a', 'b'), OfConcat('c', 'd'), OfConcat('e', 'f'));
  WriteLn(OfLower('GET'), OfLower('Post'), OfLower('put'));
  L := 'be';
  for I := 0 to 2 do
  begin
    case L + 'ta' of
      'beta': L := 'gam';
      'gamta': L := 'x';
    else
      L := L + '.';
    end;
    WriteLn(L);
  end;
end.
