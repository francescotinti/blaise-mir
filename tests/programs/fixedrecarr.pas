program fixedrecarr;
uses SysUtils;
type
  TPt = record
    X, Y: Int64;
  end;
  TSmall = record
    A: Byte;
    B: Int32;
  end;
  TPts = array[0..2] of TPt;
  TGrid = class
    FPts: TPts;
    FSm: array[1..3] of TSmall;
    procedure Fill(N: Int64);
    function Total(): Int64;
  end;
procedure TGrid.Fill(N: Int64);
var
  I: Int32;
  P: TPt;
begin
  for I := 0 to 2 do
  begin
    P.X := N + I;
    P.Y := N * I;
    FPts[I] := P;
    FSm[I + 1].A := Byte(I);
    FSm[I + 1].B := I * 100;
  end;
end;
function TGrid.Total(): Int64;
var
  I: Int32;
begin
  Result := 0;
  for I := 0 to 2 do
    Result := Result + FPts[I].X + FPts[I].Y + FSm[I + 1].A + FSm[I + 1].B;
end;
function SumPts(const A: TPts): Int64;
var
  I: Int32;
begin
  Result := 0;
  for I := 0 to 2 do
    Result := Result + A[I].X * A[I].Y;
end;
function Local(N: Int64): Int64;
var
  A, C: TPts;
  S: array[0..1] of TSmall;
  I: Int32;
  P: TPt;
begin
  for I := 0 to 2 do
  begin
    A[I].X := N + I;
    A[I].Y := 2;
  end;
  C := A;
  P := C[1];
  C[2] := P;
  S[0].A := 3;
  S[1].B := 40;
  Result := SumPts(C) + S[0].A + S[1].B + S[0].B + P.X;
end;
var
  G: TGrid;
begin
  G := TGrid.Create();
  G.Fill(5);
  WriteLn(G.Total());
  WriteLn(SumPts(G.FPts));
  WriteLn(Local(7));
  G.Free();
end.
