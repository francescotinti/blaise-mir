program IntMath;

const
  LIMIT = 10;

function Fib(N: Int): Int;
begin
  if N < 2 then
    Result := N
  else
    Result := Fib(N - 1) + Fib(N - 2);
end;

function SumTo(N: Int): Int;
var
  I: Int;
begin
  for I := 1 to N do
    Result := Result + I;
end;

function CountDown(N: Int): Int;
var
  I, Acc: Int;
begin
  Acc := 0;
  for I := N downto 0 do
  begin
    if I = 3 then
      Continue;
    if I = 1 then
      Break;
    Acc := Acc * 2 + I;
  end;
  Result := Acc;
end;

function IsEven(N: Int): Boolean;
begin
  Result := (N and 1) = 0;
end;

function Halve(N: Int): Int;
var
  H: Int;
begin
  H := 0;
  while H + H < N do
    H := H + 1;
  Result := H;
end;

function Collatz(N: Int): Int;
var
  Steps: Int;
begin
  Steps := 0;
  while N <> 1 do
  begin
    if IsEven(N) then
    begin
      N := Halve(N);
    end
    else
      N := 3 * N + 1;
    Steps := Steps + 1;
  end;
  Result := Steps;
end;

function Gcd(A, B: Int): Int;
var
  T: Int;
begin
  repeat
    if A < B then
    begin
      T := A;
      A := B;
      B := T;
    end;
    if B = 0 then
      Exit(A);
    A := A - B;
  until False;
end;

function Clamp(V, Lo, Hi: Int): Int;
var
  Inside: Boolean;
begin
  Inside := (V >= Lo) and (V <= Hi);
  if Inside then
    Exit(V);
  if not (V >= Lo) then
    Result := Lo
  else
    Result := Hi;
end;

function Loop(N: Int): Int;
var
  I, X: Int;
begin
  X := 0;
  I := 0;
  while I < N do
  begin
    X := X + I * 3 - (I xor 5);
    I := I + 1;
  end;
  Result := -X + LIMIT;
end;

begin
  WriteLn(Fib(27));
  WriteLn(SumTo(1000));
  WriteLn(CountDown(12));
  WriteLn(IsEven(10), ' ', IsEven(7));
  WriteLn(Collatz(27));
  WriteLn(Gcd(1071, 462));
  WriteLn(Clamp(5, 1, 9), ' ', Clamp(-4, 1, 9), ' ', Clamp(40, 1, 9));
  WriteLn(Loop(100000));
end.
