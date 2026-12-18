program capclos;
{ Closures that share a closure with the routine they are written in: one
  the routine received, and one it keeps in a variable of its own. }
uses
  SysUtils;
type
  TDone = reference to procedure(A: Int);
  TJob = reference to procedure;
  TText = reference to function(const S: string): string;

function Later(ADone: TDone; N: Int): TJob;
begin
  Result := procedure
    begin
      ADone(N);
    end;
end;
function Twice(): TJob;
var
  Inner: TDone;
  Sum: Int;
begin
  Sum := 0;
  Inner := procedure(A: Int) begin Sum := Sum + A; WriteLn('sum ', Sum); end;
  Result := procedure
    begin
      Inner(1);
      Inner(2);
    end;
end;
{ the shared closure given another closure by the one that shares it }
function Swap(AFirst, ASecond: TText): TText;
var
  Cur: TText;
  Calls: Int;
begin
  Cur := AFirst;
  Calls := 0;
  Result := function(const S: string): string
    begin
      Calls := Calls + 1;
      Result := Cur(S) + '#' + IntToStr(Calls);
      if Calls = 2 then
        Cur := ASecond;
      if Calls = 4 then
        Cur := nil;
      if Cur = nil then
        Result := Result + ' (last)';
    end;
end;
{ two levels: a closure that shares a closure that shares a closure }
function Chain(ADone: TDone): TJob;
var
  Mid: TJob;
begin
  Mid := procedure begin ADone(1); end;
  Result := procedure
    begin
      Mid();
      ADone(2);
      Mid();
    end;
end;
var
  J: TJob;
  T: TText;
  K: Int;
  Prefix: string;
begin
  K := 100;
  J := Later(procedure(A: Int) begin WriteLn('done ', A + K); end, 7);
  J();
  K := 200;
  J();
  J := Twice();
  J();
  J();
  Prefix := 'p' + IntToStr(K);
  T := Swap(function(const S: string): string begin Result := Prefix + ':' + S; end,
            function(const S: string): string begin Result := UpperCase(S); end);
  WriteLn(T('a'));
  WriteLn(T('b'));
  WriteLn(T('c'));
  WriteLn(T('d'));
  J := Chain(procedure(A: Int) begin K := K + A; WriteLn('chain ', K); end);
  J();
  J := nil;
  T := nil;
  WriteLn('end ', K);
end.
