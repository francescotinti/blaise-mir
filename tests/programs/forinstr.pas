program forinstr;

{ for B in S over the bytes of a string: the string is read once, the body
  may change it, and Break, Continue, Exit and an exception leave the loop. }

uses
  SysUtils;

function Hash(const S: string): Int64;
var
  B: Byte;
begin
  Result := 7;
  for B in S do
    Result := (Result * 31 + B) mod 1000003;
end;

function Grow(N: Int64): string;
var
  S: string;
  B: Byte;
  K: Int64;
begin
  S := 'ab' + IntToStr(N);
  K := 0;
  for B in S do
  begin
    { the loop runs over the string as it was }
    S := S + Chr(B + 1);
    K := K + 1;
  end;
  Result := S + ':' + IntToStr(K);
end;

function FirstDigit(const S: string): Int64;
var
  B: Byte;
begin
  Result := -1;
  for B in S do
  begin
    if B = 32 then
      Continue;
    if (B >= 48) and (B <= 57) then
    begin
      Result := B - 48;
      Break;
    end;
  end;
end;

function UpTo(const S: string; Stop: Byte): Int64;
var
  B: Byte;
  T: string;
begin
  Result := 0;
  T := S + '!';
  for B in T do
  begin
    if B = Stop then
      Exit;
    if B = 63 then
      raise Exception.Create('question mark in ' + T);
    Result := Result + 1;
  end;
end;

function Guarded(const S: string): string;
begin
  try
    Result := IntToStr(UpTo(S, 120));
  except
    on E: Exception do
      Result := E.Message;
  end;
end;

var
  I: Int64;
begin
  for I := 1 to 30 do
  begin
    Grow(I);
    Guarded('a?' + IntToStr(I));
  end;
  WriteLn(Hash('hello'), ' ', Hash(''), ' ', Hash('the quick brown fox'));
  WriteLn(Grow(5));
  WriteLn(FirstDigit('  ab 7c9'), ' ', FirstDigit('none'));
  WriteLn(Guarded('abcxdef'), ' ', Guarded('abcdef'), ' ', Guarded('ab?c'));
end.
