program constbyte;

{ The address of a byte of a string: of a const parameter it is taken in
  the string as it is; of a value parameter and of a variable the string is
  made the variable's own first. }

uses
  SysUtils;

function ByteAt(const S: string; I: Int): Int;
var
  P: PByte;
begin
  P := PByte(@S[I]);
  Result := P^;
end;

procedure Poke(S: string; I: Int);
var
  P: PByte;
begin
  P := PByte(@S[I]);
  P^ := 88;
  WriteLn('inside ', S);
end;

procedure Run();
var
  A, B: string;
  I, Sum: Int;
  P: PByte;
begin
  A := 'hello' + IntToStr(42);
  B := A;
  Sum := 0;
  for I := 0 to Length(A) - 1 do
    Sum := Sum + ByteAt(A, I);
  WriteLn('sum ', Sum);
  Poke(A, 0);
  WriteLn('after poke ', A, ' ', B);
  P := PByte(@B[1]);
  P^ := 69;
  WriteLn('own copy ', A, ' ', B);
  for I := 1 to 3 do
    Sum := Sum + ByteAt(B, I);
  WriteLn('sum ', Sum);
  try
    WriteLn(ByteAt(A, 99));
  except
    on E: Exception do
      WriteLn('out of range');
  end;
  WriteLn('end ', A, ' ', B);
end;

begin
  Run();
end.
