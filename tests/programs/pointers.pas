program Pointers;

{ Pointers through the IR: typed and untyped arithmetic, P^ read and
  written at the pointed type's width, casts between pointer types, Inc and
  Dec of a pointer, OrdAt. }

type
  PInt = ^Int;
  PI32 = ^Int32;
  PI16 = ^Int16;
  PU8 = ^UInt8;
  TPt = record
    X: Int32;
    Y: Int64;
  end;
  PPt = ^TPt;

function SumBytes(P: Pointer; N: Int): Int;
var
  B: PU8;
  I: Int;
begin
  Result := 0;
  B := PU8(P);
  for I := 1 to N do
  begin
    Result := Result + B^;
    Inc(B);
  end;
end;

procedure FillWords(P: Pointer; N, V: Int);
var
  W: PI16;
  I: Int;
begin
  W := PI16(P);
  for I := 0 to N - 1 do
  begin
    W^ := V + I * 9000;
    W := W + 1;
  end;
end;

function SumWords(P: Pointer; N: Int): Int;
var
  W: PI16;
begin
  Result := 0;
  W := PI16(P + N * 2);
  while Pointer(W) <> P do
  begin
    Dec(W);
    Result := Result + W^;
  end;
end;

function Mixed(P: Pointer; N: Int): Int;
var
  Q: PI32;
  C: PChar;
begin
  Q := PI32(P + 8);
  C := PChar(P);
  Q^ := N * -3;
  PInt(P + 16)^ := 5000000000 + N;
  PU8(P)^ := 300 + N;
  Result := Q^ + PInt(P + 16)^ + PU8(P)^;
  if (Pointer(C) = P) and (Q <> nil) and (PChar(Q) <> C) then
    Result := Result + 1;
  Inc(Q, 2);
  if Pointer(Q) = P + 16 then
    Result := Result + 10;
end;

function Rec(P: PPt; N: Int): Int;
begin
  P^.X := N;
  P^.Y := P^.X * 3;
  Inc(P^.X, 4);
  Result := P^.X + P^.Y;
end;

function Chars(const S: string): Int;
var
  I: Int;
begin
  Result := 0;
  for I := -1 to Length(S) do
    Result := Result * 3 + OrdAt(S, I);
  if Pointer(S) = nil then
    Result := -1;
end;

const
  Sep = '/';
  Greeting = 'hello';

function Consts(const S: string): string;
begin
  Result := S + Sep + Greeting;
  if S = Greeting then
    Result := Sep + Sep;
end;

{ the bytes of a string, read through its address }
function Bytes(const S: string): Int;
var
  P: PChar;
  B: PU8;
  I: Int;
begin
  P := PChar(S);
  B := PU8(P);
  Result := 0;
  for I := 1 to Length(S) do
  begin
    Result := Result * 7 + B^;
    B := B + 1;
  end;
  if PChar(Greeting) = P then
    Result := -Result;
end;

function Bits(P: Pointer; N: Int64): Int;
var
  U: UInt64;
  Q: Pointer;
begin
  U := UInt64(P);
  Q := Pointer(N);
  Result := 0;
  if Int64(P) = Int64(U) then
    Result := Result + 1;
  if Pointer(U) = P then
    Result := Result + 2;
  if Q = Pointer(N + 0) then
    Result := Result + 4;
  if PI32(Int64(P) + 8) = PI32(P + 8) then
    Result := Result + 8;
  if Int64(Q) = N then
    Result := Result + 16;
end;

function Same(const A, B: string): Boolean;
begin
  Result := Pointer(A) = Pointer(B);
end;

var
  Buf: array[0..15] of Int64;
  Pt: TPt;
  S, T: string;
  I: Int;
begin
  for I := 0 to 15 do
    Buf[I] := I * 1000003;
  WriteLn(SumBytes(@Buf, 128));
  FillWords(@Buf, 20, -7);
  WriteLn(SumWords(@Buf, 20), ' ', SumBytes(@Buf, 40));
  WriteLn(Mixed(@Buf, 7), ' ', Mixed(@Buf, -100), ' ', Buf[0], ' ', Buf[1], ' ', Buf[2]);
  WriteLn(Rec(@Pt, 11), ' ', Pt.X, ' ', Pt.Y);
  S := 'hello';
  T := S;
  WriteLn(Consts('a'), ' ', Consts('hello'), ' ', Bytes('abc'), ' ', Bytes(Greeting), ' ',
    Bits(@Buf, 12345), ' ', Bits(nil, -1));
  WriteLn(Chars(S), ' ', Chars(''), ' ', Chars('é'), ' ', Same(S, T), ' ', Same(S, 'hello' + ''));
end.
