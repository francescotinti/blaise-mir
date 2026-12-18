program qualarr;
{ An element of a module-level array written with its unit (Unit.Arr[I] := V),
  where two units export arrays of one name: fixed and dynamic, of integers
  and of strings; an index and a value that run code, in upstream's order; a
  value that replaces or empties the array the store goes to. }
uses
  SysUtils, qa.one, qa.two;

function Idx(AValue: Int): Int;
begin
  WriteLn('index ', AValue);
  Result := AValue;
end;

function Val(AValue: Int): Int;
begin
  WriteLn('value ', AValue);
  Result := AValue;
end;

function Name(AValue: Int): string;
begin
  WriteLn('name ', AValue);
  Result := 'n' + IntToStr(AValue);
end;

function Refill(AValue: Int): Int;
begin
  { the array the statement is writing to is replaced }
  qa.one.Fill(6);
  WriteLn('refill ', AValue);
  Result := AValue;
end;

function Empty(AValue: Int): string;
begin
  SetLength(qa.two.Words, 0);
  WriteLn('empty ', AValue);
  Result := 'e' + IntToStr(AValue);
end;

procedure Fixed();
var
  I: Int;
begin
  qa.one.Nums[1] := 7;
  qa.two.Nums[1] := 8;
  qa.one.Nums[Idx(2)] := Val(20);
  qa.two.Nums[Idx(3)] := Val(30);
  I := 0;
  qa.one.Nums[I] := qa.two.Nums[1] + 1;
  qa.two.Nums[I + 2] := qa.one.Nums[I] * 2;
  qa.one.Names[1] := 'a';
  qa.two.Names[1] := 'b';
  qa.one.Names[Idx(2)] := Name(2);
  qa.two.Names[Idx(3)] := Name(3) + '!';
  qa.one.Names[I] := qa.two.Names[1];
  for I := 0 to 3 do
    WriteLn(qa.one.Nums[I], ' ', qa.two.Nums[I], ' [', qa.one.Names[I], '] [', qa.two.Names[I], ']');
end;

procedure Dynamic();
var
  I: Int;
begin
  qa.one.Fill(4);
  qa.two.Fill(4);
  qa.one.Dyn[1] := 7;
  qa.two.Dyn[1] := 8;
  qa.one.Dyn[Idx(2)] := Val(20);
  qa.two.Dyn[Idx(3)] := Val(30);
  I := 0;
  qa.one.Dyn[I] := qa.two.Dyn[1] + 1;
  qa.one.Words[1] := 'a';
  qa.two.Words[1] := 'b';
  qa.one.Words[Idx(2)] := Name(2);
  qa.two.Words[Idx(3)] := Name(3) + '!';
  qa.one.Words[I] := qa.two.Words[1];
  for I := 0 to 3 do
    WriteLn(qa.one.Dyn[I], ' ', qa.two.Dyn[I], ' [', qa.one.Words[I], '] [', qa.two.Words[I], ']');
end;

procedure Replaced();
var
  I: Int;
begin
  { the value replaces qa.one.Dyn: the store goes to the array read before }
  qa.one.Dyn[1] := Refill(99);
  for I := 0 to High(qa.one.Dyn) do
    Write(qa.one.Dyn[I], ' ');
  WriteLn();
  { the value empties qa.two.Words: the old elements live to the statement's end }
  qa.two.Words[1] := Empty(5);
  WriteLn(Length(qa.two.Words));
  WriteLn(qa.one.Sum(), ' ', qa.two.Sum());
end;

procedure OutOfRange();
begin
  try
    qa.one.Dyn[Idx(40)] := Val(1);
  except
    on E: Exception do
      WriteLn('dynamic: ', E.Message);
  end;
  try
    qa.two.Nums[Idx(4)] := Val(2);
  except
    on E: Exception do
      WriteLn('fixed: ', E.Message);
  end;
  try
    qa.two.Words[Idx(0)] := Name(6);
  except
    on E: Exception do
      WriteLn('emptied: ', E.Message);
  end;
end;

begin
  Fixed();
  Dynamic();
  Replaced();
  OutOfRange();
end.
