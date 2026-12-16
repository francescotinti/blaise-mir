program openarr;

{ Open-array parameters of strings: the last index, the length, an element
  with its check; and a call that passes a list of strings written in the
  program. }

uses
  SysUtils, StrUtils;

type
  TReg = class
    Names: string;
    Count: Int64;
    procedure Define(const ANames: array of string; const ATag: string);
    procedure Fill();
  end;

function IndexOf(const Str: string; const Arr: array of string): Int;
var
  I: Int;
begin
  for I := 0 to High(Arr) do
    if Arr[I] = Str then
      Exit(I);
  Result := -1;
end;

function Join(const Sep: string; const Parts: array of string): string;
var
  I: Int;
begin
  Result := '';
  if High(Parts) < 0 then
    Exit;
  for I := Low(Parts) to High(Parts) do
  begin
    Result := Result + Parts[I];
    if I < High(Parts) then
      Result := Result + Sep;
  end;
  Result := Result + '#' + IntToStr(Length(Parts));
end;

function Past(const Parts: array of string; I: Int64): string;
begin
  Result := Parts[I];
end;

function Many(A, B, C, D: Int64; const Parts: array of string; E: Int64): Int64;
begin
  Result := A + B * 2 + C * 3 + D * 4 + E * 5 + Length(Parts[High(Parts)]) * 100;
end;

procedure TReg.Define(const ANames: array of string; const ATag: string);
var
  I: Int;
begin
  for I := 0 to High(ANames) do
  begin
    Names := Names + ANames[I] + ':' + ATag + ' ';
    Count := Count + 1;
  end;
end;

procedure TReg.Fill();
begin
  Define(['PInt32'], 'i32');
  Define(['PInt64', 'PInt'], 'i64');
  Define(['a', 'bb', 'ccc', 'dddd', 'eeeee'], 'x');
end;

var
  R: TReg;
  I: Int64;
  T: Int64;
begin
  T := 0;
  for I := 1 to 50 do
    T := T + IndexOf('gamma', ['alpha', 'beta', 'gamma', 'delta']) +
      Length(Join(', ', ['x', 'yy', 'zzz']));
  WriteLn(T, ' ', IndexOf('none', ['alpha', 'beta']), ' ', Join('-', ['one']), ' ',
    Join('+', ['p', 'q', 'r', 's']));
  WriteLn(Many(1, 2, 3, 4, ['short', 'longer one'], 5), ' ',
    IndexStr('b', ['a', 'b', 'c']), ' ', IndexText('C', ['a', 'b', 'c']), ' ',
    JoinStr('/', ['usr', 'local', 'bin']));
  R := TReg.Create();
  R.Fill();
  WriteLn(R.Count, ' ', R.Names);
  R.Free();
  try
    WriteLn(Past(['only', 'two'], 1));
    WriteLn(Past(['only', 'two'], 2));
  except
    WriteLn('out of range');
  end;
end.
