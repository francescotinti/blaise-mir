program fltstack;
{ Calls with floats and more integer arguments than registers, or more
  floats than registers: what goes on the stack, and where the routine
  called finds it. }
type
  TPaint = class
    FName: string;
    function Tab(const AText: string; AX, AY, AW, AH: Float32; ASelected, AHot: Boolean;
      AIndex, ACount: Int): Int;
    procedure Glyph(AX, AY: Float64; AGlyph: Int; const AFont: string; ASize: Float32;
      AColour, AFlags, AExtra: Int; AScale: Float64);
  end;
function Nine(A, B, C, D, E, F, G, H, I: Float64): Float64;
begin
  Result := A + B * 2 + C * 3 + D * 4 + E * 5 + F * 6 + G * 7 + H * 8 + I * 9;
end;
function Ten32(A, B, C, D, E, F, G, H, I, J: Float32): Float64;
begin
  Result := A + B * 2 + C * 3 + D * 4 + E * 5 + F * 6 + G * 7 + H * 8 + I * 9 + J * 10;
end;
function Mix(A: Int; X: Float64; B, C, D, E, F, G, H: Int; Y: Float32; const S: string): Int;
begin
  WriteLn('mix ', A, B, C, D, E, F, G, H, ' ', Trunc(X * 10), ' ', Trunc(Y * 10), ' ', S);
  Result := A + B + C + D + E + F + G + H;
end;
function Both(A, B, C, D, E, F, G: Int; P, Q, R, S, T, U, V, W, X, Y: Float64; H: Int): Float64;
begin
  WriteLn('both ', A, B, C, D, E, F, G, H);
  Result := P + Q * 2 + R * 3 + S * 4 + T * 5 + U * 6 + V * 7 + W * 8 + X * 9 + Y * 10;
end;
function TPaint.Tab(const AText: string; AX, AY, AW, AH: Float32; ASelected, AHot: Boolean;
  AIndex, ACount: Int): Int;
begin
  WriteLn('tab ', FName, ' ', AText, ' ', Trunc(AX), Trunc(AY), Trunc(AW), Trunc(AH), ' ',
    ASelected, ' ', AHot, ' ', AIndex, ' ', ACount);
  Result := AIndex * ACount;
end;
procedure TPaint.Glyph(AX, AY: Float64; AGlyph: Int; const AFont: string; ASize: Float32;
  AColour, AFlags, AExtra: Int; AScale: Float64);
begin
  WriteLn('glyph ', FName, ' ', Trunc(AX * 10), ' ', Trunc(AY * 10), ' ', AGlyph, ' ', AFont, ' ',
    Trunc(ASize * 10), ' ', AColour, ' ', AFlags, ' ', AExtra, ' ', Trunc(AScale * 100));
end;
function Half(AValue: Float64): Float64;
begin
  Result := AValue / 2;
end;
procedure Run;
var
  P: TPaint;
  W: Float32;
  D: Float64;
  N: Int;
begin
  W := 2.5;
  D := 0.25;
  WriteLn(Trunc(Nine(1, 2, 3, 4, 5, 6, 7, 8, 9)));
  WriteLn(Trunc(Nine(D, Half(4), 3, 4, 5, 6, 7, Half(D), W)));
  WriteLn(Trunc(Ten32(1, 2, 3, 4, 5, 6, 7, 8, 9, W)));
  N := Mix(1, 1.5, 2, 3, 4, 5, 6, 7, 8, W, 'text');
  WriteLn(N);
  WriteLn(Trunc(Both(1, 2, 3, 4, 5, 6, 7, 1, 2, 3, 4, 5, 6, 7, 8, D, W, 8)));
  P := TPaint.Create();
  P.FName := 'p';
  WriteLn(P.Tab('one', 1, 2, 3, W, True, False, 7, 6));
  P.Glyph(1.5, D, 65, 'mono', W, 1, 2, 3, Half(3));
  P.Free();
end;
begin
  Run();
end.
