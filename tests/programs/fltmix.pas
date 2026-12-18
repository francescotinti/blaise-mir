program fltmix;

{ Floats mixed with integers and with each other's widths: an integer
  divided by a 32-bit float, Sqrt of an integer, Format with 32-bit floats
  and strings calls return. }

uses SysUtils;

type
  TRectF = record
    X, Y, W, H: Float32;
  end;

  TConn = class
  public
    ScreenWidth, ScreenHeight: UInt32;
  end;

  TPlat = class
  public
    FConn: TConn;
    FScale: Float32;
    FLimit: Float32;
    function Bounds(): TRectF;
    function Sharp(AWidth: Float32): Boolean;
    function Describe(AWidth, AScale: Float32; X, Y: Int32): string;
    function Hex(N: Int64): string;
  end;

function RectF(AX, AY, AW, AH: Float32): TRectF;
begin
  Result.X := AX;
  Result.Y := AY;
  Result.W := AW;
  Result.H := AH;
end;

function TPlat.Bounds(): TRectF;
begin
  Result := RectF(0, 0, FConn.ScreenWidth / FScale, FConn.ScreenHeight / FScale);
end;

function TPlat.Sharp(AWidth: Float32): Boolean;
begin
  Result := (FLimit >= Sqrt(2)) and (AWidth > 0);
end;

function TPlat.Hex(N: Int64): string;
begin
  Result := IntToHex(N, 4);
end;

function TPlat.Describe(AWidth, AScale: Float32; X, Y: Int32): string;
begin
  Result := Format('stroke %g at scale %g: at %d,%d gpu %s software %s',
    [AWidth, AScale, X, Y, Hex(X), Hex(Y + 255)]);
end;

procedure Run;
var
  P: TPlat;
  R: TRectF;
  D: Float64;
begin
  P := TPlat.Create();
  P.FConn := TConn.Create();
  P.FConn.ScreenWidth := 1920;
  P.FConn.ScreenHeight := 1080;
  P.FScale := 1.25;
  P.FLimit := 1.5;
  R := P.Bounds();
  WriteLn(R.W:0:2, ' ', R.H:0:2);
  WriteLn(P.Sharp(1), ' ', P.Sharp(0));
  P.FLimit := 1.25;
  WriteLn(P.Sharp(1));
  WriteLn(P.Describe(1.5, 2, 3, 4));
  D := Sqrt(16) + Sqrt(2.25);
  WriteLn(D:0:3);
  P.FConn.Free();
  P.Free();
end;

begin
  Run();
end.
