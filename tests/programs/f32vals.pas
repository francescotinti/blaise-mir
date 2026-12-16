program f32vals;

{ 32-bit floats: a parameter and its bits, a local set from a cast, an
  argument that is a cast, one widened back to 64 bits. }

uses
  SysUtils;

function _StrToDouble(S: Pointer): Float64; external name '_StrToDouble';

function SingleBits(V: Float32): Int32;
var
  P: ^Int32;
begin
  P := Pointer(@V);
  Result := P^;
end;

function Narrow(D: Float64): Int64;
var
  F: Float32;
begin
  F := Float32(D);
  Result := SingleBits(F);
end;

function Direct(D: Float64): Int64;
begin
  Result := SingleBits(Float32(D * 2)) + SingleBits(Float32(_StrToDouble(PChar('0.1'))));
end;

function Pass(N: Int64; V: Float32; const S: string; W: Float32): Int64;
begin
  Result := N + SingleBits(V) - SingleBits(W) + Length(S);
end;

function Wide(V: Float32): Float64;
var
  L: Float32;
begin
  L := V;
  Result := L;
  Result := Result * 2;
end;

function Back(D: Float64): Float64;
var
  F: Float32;
begin
  F := Float32(D);
  Result := Wide(F);
end;

var
  I: Int64;
  T: Int64;
begin
  T := 0;
  for I := -20 to 20 do
    T := T + Narrow(I * 0.37) mod 1000 + Direct(I);
  WriteLn(Narrow(1.0), ' ', Narrow(-2.5), ' ', Narrow(0.1), ' ', Narrow(1e40), ' ', T);
  WriteLn(Pass(7, Float32(3.25), 'abc', Float32(-1.5)), ' ', Back(0.1), ' ', Back(1.5), ' ', Back(-1e-50));
end.
