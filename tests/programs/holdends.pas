{ What a condition holds to the end of its statement.  Upstream releases a
  temporary a condition read through before the branch only when it expects
  the condition to hold one; otherwise where the statement ends in the text.
  So a loop loses the one of the turn before, a jump out of the statement
  loses it, and its unwinder gives it back only for a fault between the two
  places in the text -- and never when a raise statement is written between
  them.  Every routine here loses, or keeps, exactly what upstream's does. }
program holdends;
uses SysUtils;
type
  TW = class
    Name: string;
    N: Int64;
  end;
function Mk(const A: string; N: Int64): TW;
begin
  Result := TW.Create();
  Result.Name := A + IntToStr(N);
  Result.N := N;
end;
function W2(N: Int64): Int64;
begin
  Result := 0;
  while Length(Mk('w', Result).Name) + Result < N do
    Result := Result + 1;
end;
function R2(N: Int64): Int64;
begin
  Result := 0;
  repeat
    Result := Result + 1;
  until Length(Mk('w', Result).Name) + Result > N;
end;
function K2(N: Int64): Int64;
var I: Int64;
begin
  Result := 0;
  for I := 1 to N do
    if Mk('k', I).Name = 'k2' then
      Continue
    else
      Result := Result + 1;
end;
function L2(N: Int64): string;
begin
  Result := 'n';
  if Length(Mk('q', N).Name) > 1 then
    Exit('early');
end;

type EBad = class(Exception) end;
procedure Thrower(N: Int64);
begin
  raise EBad.Create('bad' + IntToStr(N));
end;
function ThrowF(N: Int64): Int64;
begin
  Result := N;
  if N > 0 then
    raise EBad.Create('badf' + IntToStr(N));
end;
procedure A10(N: Int64);
begin
  if Length(Mk('t', N).Name) > 1 then
    Thrower(N);
end;
procedure A11(N: Int64);
var X: Int64;
begin
  X := Length(Mk('t', N).Name) + ThrowF(N);
  WriteLn(X);
end;
procedure A12(N: Int64);
begin
  if Length(Mk('t', N).Name) > 1 then
  begin
    try
      raise EBad.Create('in' + IntToStr(N));
    except
      on E: EBad do
        WriteLn('caught ', E.Message);
    end;
  end;
end;
procedure A13(N: Int64);
begin
  try
    if Length(Mk('t', N).Name) > 1 then
      raise EBad.Create('in' + IntToStr(N));
  except
    on E: EBad do
      WriteLn('caught ', E.Message);
  end;
end;
procedure A14(N: Int64);
begin
  while Length(Mk('t', N).Name) > 1 do
    Thrower(N);
end;

procedure B1(N: Int64);
begin
  if Length(Mk('t', N).Name) > 9 then
    raise EBad.Create('never')
  else
    Thrower(N);
end;
procedure B2(N: Int64);
begin
  if Length(Mk('t', N).Name) > 1 then
  begin
    if N > 5 then
      raise EBad.Create('never');
    Thrower(N);
  end;
end;
procedure B3(N: Int64);
begin
  if Length(Mk('t', N).Name) > 1 then
  begin
    Thrower(N);
    raise EBad.Create('never');
  end;
end;
procedure B4(N: Int64);
begin
  if Length(Mk('t', N).Name) > 1 then
  begin
    try
      raise EBad.Create('in' + IntToStr(N));
    except
      on E: EBad do
        WriteLn('caught ', E.Message);
    end;
    WriteLn('after');
  end;
end;
procedure B5(N: Int64);
var I: Int64;
begin
  for I := 1 to 3 do
  begin
    if Length(Mk('t', I).Name) > 1 then
    begin
      if I = 2 then
        Continue;
      if I = 3 then
        Break;
    end;
    WriteLn(I);
  end;
end;
procedure B6(N: Int64);
begin
  repeat
    N := N + 1;
    if N = 3 then
      Thrower(N);
  until Length(Mk('t', N).Name) > 9;
end;
procedure B7(N: Int64);
begin
  while (N < 3) and (Length(Mk('t', N).Name) > 1) do
    N := N + 1;
  WriteLn(N);
end;
procedure B8(N: Int64);
begin
  if Length(Mk('a', N).Name) > 1 then
    while Length(Mk('b', N).Name) + N < 8 do
    begin
      N := N + 1;
      if N = 4 then
        Exit;
    end;
end;

begin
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
    WriteLn(K2(1), K2(4));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    WriteLn(L2(4));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    A10(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    A11(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    A12(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    A13(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    A14(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    B1(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    B2(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    B3(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    B4(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    B5(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    B6(0);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    B7(0);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    B8(1);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    B8(5);
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
end.
