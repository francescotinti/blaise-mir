program localarrays;

{ Fixed arrays of plain values as locals: a block of the frame, cleared on
  entry, indexed with the bounds checked.  And string(PChar). }

uses
  SysUtils;

type
  TKind = (kNone, kText, kData, kBss);

function Digits(N: Int64): string;
var
  Buf: array[0..19] of Byte;
  I, Len: Int64;
begin
  Len := 0;
  repeat
    Buf[Len] := 48 + N mod 10;
    N := N div 10;
    Len := Len + 1;
  until N = 0;
  Result := '';
  for I := Len - 1 downto 0 do
    Result := Result + Chr(Buf[I]);
end;

function Squares(): Int64;
var
  A: array[0..7] of Int64;
  I: Int64;
begin
  { read before it is written: the array starts at zero }
  Result := A[3];
  for I := 0 to 7 do
    A[I] := I * I;
  for I := Low(A) to High(A) do
    Result := Result + A[I];
  Result := Result + Length(A) + SizeOf(A);
end;

function Based(N: Int64): Int64;
var
  A: array[5..9] of Int32;
  I: Int64;
begin
  for I := 5 to 9 do
    A[I] := I - N;
  Result := A[5] * 1000 + A[9];
end;

function Kinds(): string;
var
  K: array[0..3] of TKind;
  Flags: array[0..3] of Boolean;
  I: Int64;
begin
  K[0] := kText;
  K[2] := kBss;
  Flags[1] := True;
  Result := '';
  for I := 0 to 3 do
  begin
    Result := Result + IntToStr(Ord(K[I]));
    if Flags[I] then
      Result := Result + '!';
  end;
end;

function ViaPointer(): Int64;
var
  Buf: array[0..15] of Byte;
  P: PChar;
  Q: ^Byte;
  I: Int64;
begin
  for I := 0 to 15 do
    Buf[I] := 65 + I;
  Buf[5] := 0;
  P := PChar(@Buf[0]);
  Q := @Buf[7];
  Result := Length(string(P)) * 100 + Q^;
end;

function Outside(I: Int64): string;
var
  A: array[0..3] of Int64;
begin
  Result := 'in';
  try
    A[I] := 1;
    Result := Result + IntToStr(A[I]);
  except
    on E: Exception do
      Result := 'range';
  end;
end;

begin
  WriteLn(Digits(12345), ' ', Digits(0), ' ', Squares(), ' ', Based(2));
  WriteLn(Kinds(), ' ', ViaPointer());
  WriteLn(Outside(3), ' ', Outside(4), ' ', Outside(-1));
end.
