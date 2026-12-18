program recregs;
{ Records that come back in registers, one of each class upstream has:
  an integer of 1, 2, 4 and 8 bytes, a float of 4 and 8, and the four
  pairs of two words. }
uses
  SysUtils;
type
  TB1 = record A: UInt8; end;
  TB2 = record A, B: UInt8; end;
  TColor = record R, G, B, A: UInt8; end;
  TI8 = record A, B: Int32; end;
  TF4 = record X: Float32; end;
  TPointF = record X, Y: Float32; end;
  TD8 = record V: Float64; end;
  TII = record A, B: Int64; end;
  TRectF = record
    Left, Top, Width, Height: Float32;
    function Right(): Float32;
    function Moved(DX, DY: Float32): TRectF;
    static function Make(L, T, W, H: Float32): TRectF;
  end;
  TDD = record A, B: Float64; end;
  TID = record N: Int64; V: Float64; end;
  TDI = record V: Float64; N: Int64; end;
  TShape = class
    FColor: TColor;
    FAt: TPointF;
    function Color(): TColor;
    function At(): TPointF; virtual;
    function Box(): TRectF; virtual;
    function Tag(K: Int): TDI;
  end;

function MkB1(V: Int): TB1;
begin
  Result.A := UInt8(V);
end;
function MkB2(V: Int): TB2;
begin
  Result.A := UInt8(V);
  Result.B := UInt8(V + 1);
end;
function MkColor(R, G, B: Int): TColor;
begin
  Result.R := UInt8(R);
  Result.G := UInt8(G);
  Result.B := UInt8(B);
  Result.A := 255;
end;
function MkI8(A, B: Int32): TI8;
begin
  Result.A := A;
  Result.B := B;
end;
function MkF4(V: Float32): TF4;
begin
  Result.X := V;
end;
function MkPoint(X, Y: Float32): TPointF;
begin
  Result.X := X;
  Result.Y := Y;
end;
function MkD8(V: Float64): TD8;
begin
  Result.V := V;
end;
function MkII(A, B: Int64): TII;
begin
  Result.A := A;
  Result.B := B;
end;
function MkDD(A, B: Float64): TDD;
begin
  Result.A := A;
  Result.B := B;
end;
function MkID(N: Int64; V: Float64): TID;
begin
  Result.N := N;
  Result.V := V;
end;
function MkDI(V: Float64; N: Int64): TDI;
begin
  Result.V := V;
  Result.N := N;
end;

static function TRectF.Make(L, T, W, H: Float32): TRectF;
begin
  Result.Left := L;
  Result.Top := T;
  Result.Width := W;
  Result.Height := H;
end;
function TRectF.Right(): Float32;
begin
  Result := Left + Width;
end;
function TRectF.Moved(DX, DY: Float32): TRectF;
begin
  Result := TRectF.Make(Left + DX, Top + DY, Width, Height);
end;

function TShape.Color(): TColor;
begin
  Result := FColor;
end;
function TShape.At(): TPointF;
begin
  Result := FAt;
end;
function TShape.Box(): TRectF;
begin
  Result := TRectF.Make(FAt.X, FAt.Y, 10.0, 20.0);
end;
function TShape.Tag(K: Int): TDI;
begin
  Result := MkDI(FAt.X * K, K * 1000);
end;

{ a result passed straight on, and one returned straight on }
function Twice(const P: TPointF): TPointF;
begin
  Result := MkPoint(P.X * 2.0, P.Y * 2.0);
end;
function Through(S: TShape): TRectF;
begin
  Result := S.Box().Moved(1.0, 2.0);
end;

var
  B1: TB1;
  B2: TB2;
  C: TColor;
  I8: TI8;
  F4: TF4;
  P: TPointF;
  D8: TD8;
  II: TII;
  R: TRectF;
  DD: TDD;
  ID: TID;
  DI: TDI;
  S: TShape;
  Guard1, Guard2: Int64;
begin
  B1 := MkB1(200);
  WriteLn(B1.A);
  B2 := MkB2(254);
  WriteLn(B2.A, ' ', B2.B);
  C := MkColor(10, 20, 30);
  WriteLn(C.R, ' ', C.G, ' ', C.B, ' ', C.A);
  I8 := MkI8(-5, 7);
  WriteLn(I8.A, ' ', I8.B);
  F4 := MkF4(1.5);
  WriteLn(FloatToStr(F4.X));
  P := MkPoint(2.5, -3.25);
  WriteLn(FloatToStr(P.X), ' ', FloatToStr(P.Y));
  D8 := MkD8(6.125);
  WriteLn(FloatToStr(D8.V));
  II := MkII(-1, 123456789012);
  WriteLn(II.A, ' ', II.B);
  R := TRectF.Make(1.0, 2.0, 3.0, 4.0);
  WriteLn(FloatToStr(R.Left), ' ', FloatToStr(R.Top), ' ', FloatToStr(R.Width), ' ', FloatToStr(R.Height));
  WriteLn(FloatToStr(R.Right()));
  R := R.Moved(10.0, 20.0);
  WriteLn(FloatToStr(R.Left), ' ', FloatToStr(R.Top), ' ', FloatToStr(R.Right()));
  DD := MkDD(0.5, -0.25);
  WriteLn(FloatToStr(DD.A), ' ', FloatToStr(DD.B));
  ID := MkID(42, 8.5);
  WriteLn(ID.N, ' ', FloatToStr(ID.V));
  DI := MkDI(9.75, -42);
  WriteLn(FloatToStr(DI.V), ' ', DI.N);
  P := Twice(MkPoint(1.25, 4.0));
  WriteLn(FloatToStr(P.X), ' ', FloatToStr(P.Y));
  { what lies beside a small record is left alone }
  Guard1 := 1111;
  Guard2 := 2222;
  C := MkColor(1, 2, 3);
  WriteLn(Guard1, ' ', Guard2, ' ', C.B);
  S := TShape.Create();
  S.FColor := MkColor(7, 8, 9);
  S.FAt := MkPoint(100.0, 200.0);
  C := S.Color();
  WriteLn(C.R, ' ', C.G, ' ', C.B);
  P := S.At();
  WriteLn(FloatToStr(P.X), ' ', FloatToStr(P.Y));
  R := S.Box();
  WriteLn(FloatToStr(R.Left), ' ', FloatToStr(R.Right()), ' ', FloatToStr(R.Height));
  DI := S.Tag(3);
  WriteLn(FloatToStr(DI.V), ' ', DI.N);
  R := Through(S);
  WriteLn(FloatToStr(R.Left), ' ', FloatToStr(R.Top));
  WriteLn(FloatToStr(S.Box().Right()), ' ', FloatToStr(MkPoint(3.0, 4.0).X));
  S.Free();
end.
