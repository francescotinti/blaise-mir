program buffers;
{ Strings resized in place, bytes through a PChar, tables of constants. }

uses
  SysUtils;

const
  Names: array[0..3] of string = ('zero', 'one', 'two', 'three');
  Weights: array[0..4] of Int64 = (1, 10, 100, 1000, 10000);

function Reversed(const S: string): string;
var
  I, N: Int64;
  P: PChar;
begin
  N := Length(S);
  SetLength(Result, N);
  P := PChar(Result);
  for I := 0 to N - 1 do
    P[I] := S[N - 1 - I];
end;

function Checksum(const S: string): Int64;
var
  P: PChar;
  I: Int64;
begin
  Result := 0;
  P := PChar(S);
  for I := 0 to Length(S) - 1 do
    Result := Result * 31 + P[I];
end;

procedure Pad(var S: string; AWidth: Int64);
var
  Old, I: Int64;
  P: PChar;
begin
  Old := Length(S);
  if Old >= AWidth then
    Exit;
  SetLength(S, AWidth);
  P := PChar(S);
  for I := Old to AWidth - 1 do
    P[I] := 46;
end;

function NameOf(I: Int64): string;
begin
  Result := Names[I];
end;

function Weighted(const S: string): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to 4 do
    if I < Length(S) then
      Result := Result + Weights[I] * (S[I] - 48);
end;

procedure Shrink();
var
  S, T: string;
begin
  S := 'abcdef' + IntToStr(7);
  T := S;
  SetLength(S, 3);
  WriteLn(S, ' ', T, ' ', Length(S));
  SetLength(S, 0);
  WriteLn('[', S, '] ', Length(S));
end;

var
  S: string;
  I: Int64;
begin
  WriteLn(Reversed('hello'), ' ', Reversed(''), ' ', Reversed('x'));
  WriteLn(Checksum('abc'), ' ', Checksum(''));
  S := 'ab';
  Pad(S, 6);
  WriteLn(S, ' ', Length(S));
  Pad(S, 3);
  WriteLn(S);
  for I := 0 to 3 do
    Write(NameOf(I), ' ');
  WriteLn();
  WriteLn(Weighted('12345'), ' ', Weighted('9'));
  Shrink();
  try
    WriteLn(NameOf(4));
  except
    WriteLn('range');
  end;
end.
