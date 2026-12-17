program condheld;
uses SysUtils;
type
  TBox = class
    N: Int;
    Name: string;
  end;
function Make(N: Int): TBox;
begin
  Result := TBox.Create();
  Result.N := N;
  Result.Name := 'b' + IntToStr(N);
end;
function Turns(Limit: Int): Int;
begin
  Result := 0;
  while Make(Limit).N > Result do
    Inc(Result);
end;
function Leaves(Limit: Int): Int;
begin
  Result := 0;
  while Make(Limit).N > Result do
  begin
    Inc(Result);
    if Result = 2 then
      Exit;
  end;
end;
function Breaks(Limit: Int): Int;
begin
  Result := 0;
  while Make(Limit).N > Result do
  begin
    Inc(Result);
    if Result = 2 then
      Break;
  end;
end;
function Until1(Limit: Int): Int;
begin
  Result := 0;
  repeat
    Inc(Result);
  until Make(Limit).N <= Result;
end;
procedure Throws(Limit: Int);
begin
  if Make(Limit).N > 2 then
    raise Exception.Create('big');
  WriteLn('small');
end;
begin
  WriteLn(Turns(5));
  WriteLn(Leaves(5));
  WriteLn(Breaks(5));
  WriteLn(Until1(5));
  try
    Throws(5);
  except
    on E: Exception do WriteLn(E.Message);
  end;
  Throws(1);
end.
