{ A field of the record a call returned, read in a condition: upstream takes
  the value with a reference of its own, lets the record go at once, and
  gives that reference back where the statement ends -- or loses it, as in
  holdends. }
program holdrecs;
uses SysUtils;
type
  TRef = record
    UnitName: string;
    TypeName: string;
  end;
  EBad = class(Exception) end;
function Make(const A, B: string): TRef;
begin
  Result.UnitName := A + '!';
  Result.TypeName := B + '?';
end;
function Skips(ACount: Int64): string;
var
  I: Int64;
begin
  Result := '';
  for I := 1 to ACount do
    if Length(Make('m', IntToStr(I)).TypeName) > 1 then
    begin
      if I = 2 then
        Continue;
      if I = 5 then
        Break;
      Result := Result + 'a';
    end;
end;
function Leaves(N: Int64): string;
begin
  Result := 'n';
  if Length(Make('q', IntToStr(N)).UnitName) > 1 then
    Exit('early' + IntToStr(N));
end;
procedure Throws(N: Int64);
begin
  if Length(Make('t', IntToStr(N)).UnitName) > 1 then
    raise EBad.Create('bad' + IntToStr(N));
end;
function Whiles(N: Int64): Int64;
begin
  Result := 0;
  while Length(Make('w', IntToStr(Result)).TypeName) > 1 do
  begin
    Result := Result + 1;
    if Result = N then
      Break;
  end;
end;
function W2(N: Int64): Int64;
begin
  Result := 0;
  while Length(Make('w', IntToStr(Result)).TypeName) + Result < N do
    Result := Result + 1;
end;
function R2(N: Int64): Int64;
begin
  Result := 0;
  repeat
    Result := Result + 1;
  until Length(Make('w', IntToStr(Result)).TypeName) + Result > N;
end;
function F2(N: Int64): Int64;
var I: Int64;
begin
  Result := 0;
  for I := 1 to Length(Make('w', IntToStr(N)).TypeName) do
    Result := Result + 1;
end;
function K2(N: Int64): Int64;
var I: Int64;
begin
  Result := 0;
  for I := 1 to N do
    if Make('k', IntToStr(I)).TypeName = '2?' then
      Continue
    else
      Result := Result + 1;
end;

begin
  try
    WriteLn(Skips(1), Skips(2), Skips(7));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    WriteLn(Leaves(3), Leaves(4));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    Throws(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    WriteLn(Whiles(1), Whiles(3));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    WriteLn(W2(2), W2(6));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    WriteLn(R2(1), R2(6));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    WriteLn(F2(3));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    WriteLn(K2(1), K2(4));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
end.
