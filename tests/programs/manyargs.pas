program ManyArgs;

{ Routines with more than six parameters: the seventh onwards is passed on
  the stack.  Both directions, IR calling IR and IR calling upstream's code. }

uses
  SysUtils;

type
  TAcc = class
  public
    FBase: Int;
    function Mix(A, B, C, D, E: Int; F: Int32; G: UInt8; const S: string): Int;
    function Seven(A, B, C, D, E, F: Int): Int;
    procedure Fill(A, B, C, D, E, F: Int; var ATotal: Int; out AText: string);
  end;

function TAcc.Mix(A, B, C, D, E: Int; F: Int32; G: UInt8; const S: string): Int;
begin
  Result := FBase + A + 2 * B + 3 * C + 4 * D + 5 * E + 6 * F + 7 * G + Length(S);
end;

function TAcc.Seven(A, B, C, D, E, F: Int): Int;
begin
  Result := FBase * 1000000 + A * 100000 + B * 10000 + C * 1000 + D * 100 + E * 10 + F;
end;

procedure TAcc.Fill(A, B, C, D, E, F: Int; var ATotal: Int; out AText: string);
begin
  ATotal := ATotal + A + B + C + D + E + F;
  AText := IntToStr(ATotal) + '/' + IntToStr(FBase);
end;

function Eight(A, B, C, D, E, F, G, H: Int): Int;
begin
  Result := ((((((A * 10 + B) * 10 + C) * 10 + D) * 10 + E) * 10 + F) * 10 + G) * 10 + H;
end;

function Nine(A: Int8; B: Int16; C: Int32; D: Int64; E: UInt8; F: UInt16; G: UInt32;
  H: Boolean; I: Int8): Int64;
begin
  Result := A + B + C + D + E + F + G + I;
  if H then
    Result := -Result;
end;

function Join(const A, B, C, D, E, F, G: string; H: string): string;
begin
  H := H + '.';
  Result := A + B + C + D + E + F + G + H;
end;

{ kept by upstream: WriteLn }
function Shown(A, B, C, D, E, F, G: Int; const S: string): Int;
begin
  WriteLn('  shown ', G, ' ', S);
  Result := A + B + C + D + E + F + G;
end;

function Calls(N: Int): Int;
var
  Acc: TAcc;
  T: Int;
  S: string;
begin
  Acc := TAcc.Create();
  Acc.FBase := N;
  T := 5;
  Acc.Fill(1, 2, 3, 4, 5, 6, T, S);
  Result := Eight(1, 2, 3, 4, 5, 6, 7, N) + Acc.Mix(N, 1, 2, 3, 4, -5, 250, S + 'tail') +
    Shown(N, N, N, N, N, N, Eight(0, 0, 0, 0, 0, 0, N, 1), IntToStr(T) + S) + Acc.Seven(1, 2, 3, 4, 5, 6);
  Acc.Free();
end;

begin
  WriteLn(Eight(1, 2, 3, 4, 5, 6, 7, 8));
  WriteLn(Nine(-1, -300, -70000, 5000000000, 255, 65535, 4000000000, False, -128));
  WriteLn(Nine(-1, -300, -70000, 5000000000, 255, 65535, 4000000000, True, 127));
  WriteLn(Join('a', 'b', 'c', 'd', 'e', 'f', 'g', IntToStr(8)));
  WriteLn(Calls(3));
  WriteLn(Calls(9));
end.
