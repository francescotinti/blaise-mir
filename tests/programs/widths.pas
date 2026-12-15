program Widths;

{ Integer widths, signedness and the places a value is brought back to its
  type.  The main block is compiled by upstream either way, so it drives the
  routines below with the same arguments in both builds. }

uses
  SysUtils;

type
  TColour = (cRed, cGreen, cBlue, cBlack);

var
  Calls: Int;
  V32: Int32;
  V8: Byte;
  V64: Int64;
  Flag: Boolean;

function Add32(A, B: Int32): Int32;
begin
  Result := A + B;
end;

function Add32To64(A, B: Int32): Int64;
begin
  Result := A + B;
end;

function Mul32To64(A, B: Int32): Int64;
begin
  Result := A * B;
end;

function AddU32To64(A, B: UInt32): Int64;
begin
  Result := A + B;
end;

function AddByte(A, B: Byte): Int64;
begin
  Result := A + B;
end;

function AddByteB(A, B: Byte): Byte;
begin
  Result := A + B;
end;

function Sub8(A, B: Int8): Int64;
begin
  Result := A - B;
end;

function Sub16(A, B: Int16): Int16;
begin
  Result := A - B;
end;

function AddU16(A, B: UInt16): UInt16;
begin
  Result := A + B;
end;

function Shr32(A: Int32; N: Int): Int64;
begin
  Result := A shr N;
end;

function Shr64(A: Int64; N: Int): Int64;
begin
  Result := A shr N;
end;

function Shl32(A: Int32; N: Int): Int64;
begin
  Result := A shl N;
end;

function Shl64(A: Int64): Int64;
begin
  Result := A shl 4;
end;

function ShrU32(A: UInt32): Int64;
begin
  Result := A shr 3;
end;

function DivMod(A, B: Int64): Int64;
begin
  Result := (A div B) * 1000 + (A mod B);
end;

function DivMod32(A, B: Int32): Int32;
begin
  Result := (A div B) * 1000 + (A mod B);
end;

function DivU(A, B: UInt64): UInt64;
begin
  Result := A div B;
end;

function ModU(A, B: UInt64): UInt64;
begin
  Result := A mod B;
end;

function DivConst(A: Int64): Int64;
begin
  Result := A div 7 + A mod 7;
end;

function CmpU32(A, B: UInt32): Boolean;
begin
  Result := A < B;
end;

function CmpMixed(A: Int32; B: UInt32): Boolean;
begin
  Result := A < B;
end;

function CmpWide(A: Int32; B: Int64): Boolean;
begin
  Result := A < B;
end;

function CmpU64(A, B: UInt64): Boolean;
begin
  Result := A < B;
end;

function CmpSum(A, B, C: Int32): Boolean;
begin
  Result := A + B > C;
end;

function CmpByte(A, B: Byte): Boolean;
begin
  Result := A >= B;
end;

function Neg32(A: Int32): Int32;
begin
  Result := -A;
end;

function NotInt(A: Int64): Int64;
begin
  Result := not A;
end;

function Not32(A: Int32): Int64;
begin
  Result := not A;
end;

function NotByte(A: Byte): Int64;
begin
  Result := not A;
end;

function Widen(A: Int32): Int64;
begin
  Result := A;
end;

function Narrow(A: Int64): Int32;
begin
  Result := A;
end;

function NarrowB(A: Int64): Byte;
begin
  Result := A;
end;

function CastB(A: Int64): Int64;
begin
  Result := Byte(A) + Int8(A) + Int32(A) + UInt32(A) + Int16(A);
end;

function U64Next(A: UInt64): UInt64;
begin
  Result := A + 1;
end;

function AndB(A, B: Boolean): Boolean;
begin
  Result := A and B;
end;

function XorB(A, B: Boolean): Boolean;
begin
  Result := A xor B;
end;

function NotB(A: Boolean): Boolean;
begin
  Result := not A;
end;

function Side(V: Boolean): Boolean;
begin
  Calls := Calls + 1;
  Result := V;
end;

function ShortAnd(A: Boolean): Boolean;
begin
  Result := A and Side(True);
end;

function ShortOr(A: Boolean): Boolean;
begin
  Result := A or Side(False);
end;

function Chain(A, B, C: Int): Boolean;
begin
  Result := ((A < B) and (B < C)) or ((A > B) and (B > C) and Side(True));
end;

function SumBytes: Int64;
var
  B: Byte;
begin
  for B := 0 to 255 do
    Result := Result + B;
  Result := Result * 1000 + B;
end;

function SumDown(N: Int32): Int64;
var
  I: Int32;
begin
  for I := N downto -3 do
    Result := Result + I;
  Result := Result * 100 + I;
end;

function LoopEnd(A, B: Int8): Int64;
var
  I: Int8;
begin
  Result := 0;
  for I := A to B do
  begin
    if I = 100 then
      Continue;
    Result := Result + 1;
    if I = 126 then
      Break;
  end;
  Result := Result * 1000 + I;
end;

function EmptyLoop(A, B: Int): Int64;
var
  I: Int;
begin
  I := 77;
  for I := A to B do
    Result := Result + 1;
  Result := Result * 1000 + I;
end;

function IncDec(A: Int32; S: Int): Int32;
var
  B: Byte;
  W: Int64;
begin
  B := 250;
  Inc(B, 10);
  Inc(A);
  Inc(A, S);
  Dec(A, 3);
  W := 5;
  Dec(W);
  Dec(W, S);
  Result := A + B + W;
end;

function Name(C: TColour): Int;
begin
  case C of
    cRed: Result := 10;
    cGreen, cBlue: Result := 20;
  else
    Result := 30;
  end;
end;

function Bucket(N: Int): Int;
begin
  case N of
    0: Result := 0;
    1..9: Result := 1;
    10..99, -99..-10: Result := 2;
    1000: Result := 3;
  else
    Result := -1;
  end;
end;

function CaseNoElse(N: Int32): Int;
begin
  Result := 5;
  case N of
    1: Result := 6;
    2: Exit(7);
  end;
  Result := Result + 100;
end;

function NextColour(C: TColour): TColour;
begin
  if C = cBlack then
    Result := cRed
  else if C < cBlue then
    Result := cBlue
  else
    Result := cBlack;
end;

function OrdOf(C: TColour; B: Boolean; X: Byte): Int;
begin
  Result := Ord(C) * 100 + Ord(B) * 10 + Ord(X);
end;

function ColourSum: Int;
var
  C: TColour;
begin
  for C := cRed to cBlack do
    Result := Result * 2 + Ord(C);
end;

procedure Bump32(var X: Int32; By: Int);
begin
  X := X + By;
end;

procedure Bump8(var X: Byte);
begin
  X := X + 1;
  Inc(X, 2);
end;

procedure SetOut(out X: Int64; out F: Boolean; V: Int);
begin
  X := V * 3;
  F := V > 2;
end;

function ReadVar32(var X: Int32): Int64;
begin
  Result := X;
  Result := Result * 2;
end;

function IsNil(P: Pointer): Boolean;
begin
  Result := P = nil;
end;

function SamePtr(P, Q: Pointer): Boolean;
begin
  Result := (P = Q) and (P <> nil);
end;

function PassThrough(P: Pointer): Pointer;
var
  Q: Pointer;
begin
  Q := P;
  if Q = nil then
    Exit(nil);
  Result := Q;
end;

function ConstArgs(const A: Int; const B: Byte; const S: string): Int;
begin
  Result := A * 2 + B;
end;

function Compose(A: Int32): Int64;
begin
  Result := Widen(Add32(A, A)) + Mul32To64(A, 2) + Narrow(4294967296 + A);
end;

function SafeDiv(A, B: Int): Int;
begin
  try
    Result := DivMod(A, B);
  except
    on E: EDivByZero do
      Result := -777;
  end;
end;

begin
  WriteLn(Add32(2000000000, 2000000000), ' ', Add32To64(2000000000, 2000000000));
  WriteLn(Mul32To64(100000, 100000), ' ', AddU32To64(4000000000, 4000000000));
  WriteLn(AddByte(200, 100), ' ', AddByteB(200, 100), ' ', Sub8(-100, 100));
  WriteLn(Sub16(-30000, 30000), ' ', AddU16(60000, 10000));
  WriteLn(Shr32(-8, 1), ' ', Shr64(-8, 1), ' ', Shl32(1000000000, 4), ' ', Shl64(1000000000));
  WriteLn(Shr32(-8, 33), ' ', Shr64(-8, 65), ' ', Shl32(3, 31), ' ', ShrU32(4000000000));
  WriteLn(DivMod(-7, 2), ' ', DivMod(7, -2), ' ', DivMod(-7, -2), ' ', DivMod32(-7, 2));
  WriteLn(DivU(18446744073709551615, 3), ' ', ModU(18446744073709551615, 10), ' ', DivConst(-100));
  WriteLn(CmpU32(4000000000, 1), ' ', CmpMixed(-1, 1), ' ', CmpWide(-1, 1), ' ',
    CmpU64(18446744073709551615, 1));
  WriteLn(CmpSum(2000000000, 2000000000, 5), ' ', CmpByte(200, 100), ' ', CmpByte(1, 100));
  WriteLn(Neg32(-2147483648), ' ', NotInt(5), ' ', Not32(5), ' ', NotByte(5));
  WriteLn(Widen(-5), ' ', Narrow(4294967301), ' ', NarrowB(513), ' ', CastB(-2), ' ', CastB(70000));
  WriteLn(U64Next(18446744073709551615));
  WriteLn(AndB(True, False), ' ', XorB(True, False), ' ', XorB(True, True), ' ', NotB(False));
  Calls := 0;
  WriteLn(ShortAnd(False), ' ', ShortAnd(True), ' ', ShortOr(True), ' ', ShortOr(False), ' ', Calls);
  WriteLn(Chain(1, 2, 3), ' ', Chain(3, 2, 1), ' ', Chain(1, 3, 2), ' ', Calls);
  WriteLn(SumBytes(), ' ', SumDown(4), ' ', LoopEnd(120, 127), ' ', LoopEnd(99, 101));
  WriteLn(EmptyLoop(5, 4), ' ', EmptyLoop(5, 5), ' ', EmptyLoop(-2, 2));
  WriteLn(IncDec(2147483647, 5), ' ', IncDec(0, -1));
  WriteLn(Name(cRed), ' ', Name(cBlue), ' ', Name(cBlack));
  WriteLn(Bucket(0), ' ', Bucket(5), ' ', Bucket(-50), ' ', Bucket(1000), ' ', Bucket(500), ' ',
    Bucket(4294967296));
  WriteLn(CaseNoElse(1), ' ', CaseNoElse(2), ' ', CaseNoElse(3));
  WriteLn(Ord(NextColour(cBlack)), ' ', Ord(NextColour(cRed)), ' ', Ord(NextColour(cBlue)));
  WriteLn(OrdOf(cBlue, True, 9), ' ', ColourSum());
  V32 := 2147483647;
  Bump32(V32, 2);
  V8 := 254;
  Bump8(V8);
  SetOut(V64, Flag, 5);
  WriteLn(V32, ' ', V8, ' ', V64, ' ', Flag, ' ', ReadVar32(V32));
  WriteLn(IsNil(nil), ' ', IsNil(@V32), ' ', SamePtr(@V32, @V32), ' ', SamePtr(@V32, @V8),
    ' ', PassThrough(nil) = nil, ' ', PassThrough(@V8) = @V8);
  WriteLn(ConstArgs(20, 2, 'x'), ' ', Compose(1500000000));
  WriteLn(SafeDiv(7, 2), ' ', SafeDiv(7, 0));
end.
