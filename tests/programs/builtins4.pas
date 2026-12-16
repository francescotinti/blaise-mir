program builtins4;

{ The process number, the absolute value and the reading of a float, an
  integer taken as an address. }

uses
  SysUtils;

var
  GMark: Pointer;

function SamePid(): Boolean;
var
  A, B: Int64;
begin
  A := GetProcessID();
  B := GetProcessID();
  Result := (A = B) and (A > 0);
end;

function Dist(X, Y: Float64): Float64;
begin
  Result := Abs(X - Y);
end;

function Bits(X: Float64): Int64;
var
  P: ^Int64;
begin
  P := Pointer(@X);
  Result := P^;
end;

function Read(const S: string): Float64;
begin
  Result := StrToDouble(S);
end;

function ReadMade(N: Int64): Float64;
begin
  { the string is made for the call }
  Result := StrToDouble(IntToStr(N) + '.25');
end;

procedure Mark(N: UInt);
var
  S: UInt;
begin
  S := N;
  GMark := Pointer(S);
end;

function MarkIs(N: UInt): Boolean;
begin
  Result := GMark = Pointer(N);
end;

function MakeAndDrop(N: Int64): Boolean;
var
  D: string;
begin
  D := 'b4dir-' + IntToStr(GetProcessID()) + '-' + IntToStr(N);
  ForceDirectories(D);
  Result := DirectoryExists(D);
  { the name is made again for the call }
  RemoveDir('b4dir-' + IntToStr(GetProcessID()) + '-' + IntToStr(N));
  Result := Result and not DirectoryExists(D);
  RemoveDir(D);
end;

var
  I: Int64;
  Zero: Float64;
begin
  WriteLn(SamePid());
  WriteLn(Bits(Dist(1.5, 4.0)));
  WriteLn(Bits(Dist(4.0, 1.5)));
  Zero := 0.0;
  WriteLn(Bits(Abs(-Zero)));
  WriteLn(Bits(Abs((Zero - Zero) / (Zero - Zero))) > 0);
  WriteLn(Bits(Read('3.5')));
  WriteLn(Bits(Read('-1e300')));
  WriteLn(Bits(Read('0.1')));
  for I := 1 to 200 do
    if Bits(ReadMade(I)) = 0 then
      WriteLn('zero');
  WriteLn(Bits(ReadMade(7)));
  WriteLn(MakeAndDrop(1), ' ', MakeAndDrop(2));
  Mark(3);
  WriteLn(MarkIs(3));
  WriteLn(MarkIs(4));
end.
