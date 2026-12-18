program nestfor;

{ A for-in over a list, written in a nested routine with the parent's
  variable as the loop's and the parent's list as the collection.  A record
  type declared in the routine that uses it. }

uses SysUtils, Generics.Collections;

function Report(const AGoal: string; AFail: Boolean): Int64;
var
  Line: string;
  Log: TList<string>;
  N: Int64;
  Count: Int64;

  function Build(const AStep: string): Boolean;
  begin
    Result := not AFail;
    Log.Add(AStep);
    if Result then
      Exit;
    WriteLn(AStep, ' failed after:');
    for Line in Log do
      WriteLn('  ', Line);
    for N := 3 to 5 do
      Count := Count + N;
  end;

begin
  Count := 0;
  Log := TList<string>.Create();
  Log.Add(AGoal);
  Build('compile');
  Build('link');
  WriteLn('last line: ', Line);
  Result := Count + Log.Count;
  Log.Free();
end;

function Brackets(const AText: string): Int64;
type
  TPair = record
    Open, Close: Int64;
  end;
var
  Stack: array of Int64;
  Pairs: array of TPair;
  Tmp: TPair;
  Top, NPairs, I, K: Int64;
begin
  SetLength(Stack, Length(AText));
  SetLength(Pairs, Length(AText));
  Top := 0;
  NPairs := 0;
  for I := 0 to Length(AText) - 1 do
    if AText[I] = Ord('(') then
    begin
      Stack[Top] := I;
      Top := Top + 1;
    end
    else if (AText[I] = Ord(')')) and (Top > 0) then
    begin
      Top := Top - 1;
      Pairs[NPairs].Open := Stack[Top];
      Pairs[NPairs].Close := I;
      NPairs := NPairs + 1;
    end;
  for I := 1 to NPairs - 1 do
  begin
    K := I;
    while (K > 0) and (Pairs[K - 1].Open > Pairs[K].Open) do
    begin
      Tmp := Pairs[K];
      Pairs[K] := Pairs[K - 1];
      Pairs[K - 1] := Tmp;
      K := K - 1;
    end;
  end;
  Result := 0;
  for I := 0 to NPairs - 1 do
  begin
    WriteLn(Pairs[I].Open, '..', Pairs[I].Close);
    Result := Result * 31 + Pairs[I].Open * 7 + Pairs[I].Close;
  end;
end;

procedure Run;
begin
  WriteLn(Report('clean', False));
  WriteLn(Report('clean', True));
  WriteLn(Brackets('a(b(c)d)(e)((f))'));
end;

begin
  Run();
end.
