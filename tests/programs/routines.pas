program Routines;

function Fib(N: Int): Int;
begin
  if N < 2 then
    Result := N
  else
    Result := Fib(N - 1) + Fib(N - 2);
end;

function Greet(const AName: string): string;
begin
  Result := 'Hello, ' + AName;
end;

procedure Risky(A: Int);
begin
  try
    if A > 3 then
      WriteLn('big');
  finally
    WriteLn('done');
  end;
end;

begin
  WriteLn(Fib(20));
  WriteLn(Greet('world'));
  Risky(5);
end.
