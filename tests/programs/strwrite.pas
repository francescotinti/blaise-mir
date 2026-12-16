program strwrite;
uses SysUtils;
procedure Put(var S: string; AOffset: Int; V: UInt32);
begin
  S[AOffset] := Byte((V shr 8) and $FF);
  S[AOffset + 1] := Byte(V and $FF);
end;
function Ramp(N: Int64): string;
var
  I: Int64;
  L: string;
begin
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I] := Chr(65 + I mod 26);
  L := Result;
  L[0] := 'z';
  Result := Result + L;
end;
var
  S, T: string;
begin
  S := 'abcdef';
  T := S;
  Put(S, 2, $4142);
  WriteLn(S, ' ', T, ' ', Ramp(5));
  try
    Put(S, 5, 7);
    WriteLn('not reached');
  except
    on E: Exception do
      WriteLn('caught ', S, ' ', T);
  end;
  T := '';
  try
    Put(T, 0, 7);
  except
    on E: Exception do
      WriteLn('caught empty');
  end;
end.
