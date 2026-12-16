program recresults;
{ Functions whose result is a record with nothing counted in it: one that
  fits the result register, and larger ones that come back through a buffer
  of the caller's. }

type
  TPair = record
    A: Int32;
    B: Int32;
  end;
  TBig = record
    A: Int64;
    B: Int64;
    C: Int64;
  end;
  TOdd = record
    A: Byte;
    B: Byte;
    C: Byte;
  end;
  TBox = class
  private
    FBig: TBig;
    FPair: TPair;
  public
    function Pair(AX: Int32): TPair;
    function Big(AX: Int64): TBig;
    function Stored(): TBig;
    procedure SetPair(AX: Int32);
    function PairSum(): Int64;
    function Scale(AX: Int64): TBig; virtual;
  end;
  TBox2 = class(TBox)
  public
    function Scale(AX: Int64): TBig; override;
  end;

var
  GBig: TBig;
  GPair: TPair;

function MakePair(AX, AY: Int32): TPair;
begin
  Result.A := AX;
  Result.B := AY;
end;

function MakeBig(AX: Int64): TBig;
begin
  Result.A := AX;
  Result.B := AX + 1;
  Result.C := AX + 2;
end;

function MakeOdd(AX: Byte): TOdd;
begin
  Result.A := AX;
  Result.C := AX + 1;
end;

function Again(AX: Int64): TBig;
begin
  Result := MakeBig(AX);
  Result.B := Result.B * 2;
end;

function Swapped(const APair: TPair): TPair;
begin
  Result := MakePair(APair.B, APair.A);
end;

function Early(AX: Int64): TBig;
begin
  Result := MakeBig(0);
  if AX < 0 then
    Exit;
  Result.A := AX;
end;

function TBox.Pair(AX: Int32): TPair;
begin
  Result := MakePair(AX, AX + 1);
end;

function TBox.Big(AX: Int64): TBig;
begin
  FBig := MakeBig(AX);
  Result := FBig;
end;

function TBox.Stored(): TBig;
begin
  Result := FBig;
end;

procedure TBox.SetPair(AX: Int32);
begin
  FPair := MakePair(AX, AX * 2);
end;

function TBox.PairSum(): Int64;
begin
  Result := FPair.A + FPair.B;
end;

function TBox.Scale(AX: Int64): TBig;
begin
  Result := MakeBig(AX * 10);
end;

function TBox2.Scale(AX: Int64): TBig;
begin
  Result := MakeBig(AX * 100);
end;

procedure IntoVar(var ABig: TBig; var APair: TPair);
begin
  ABig := MakeBig(1);
  APair := MakePair(1, 2);
end;

procedure IntoGlobal();
begin
  GBig := MakeBig(2);
  GPair := MakePair(3, 4);
end;

function SumBig(const ABig: TBig): Int64;
begin
  Result := ABig.A + ABig.B + ABig.C;
end;

function SelfFed(): Int64;
var
  L: TBig;
begin
  { the variable is cleared before the argument that reads it is evaluated }
  L := MakeBig(40);
  L := MakeBig(L.A);
  Result := L.A + L.C;
end;

function Use(AX: Int64): Int64;
var
  P, Q: TPair;
  G: TBig;
  O: TOdd;
  Box: TBox;
begin
  P := MakePair(1, 2);
  Q := Swapped(P);
  G := MakeBig(AX);
  O := MakeOdd(7);
  Box := TBox.Create();
  Result := P.A + Q.A * 10 + G.C + O.C + MakePair(5, 6).B + SumBig(MakeBig(AX));
  G := Box.Big(AX);
  Result := Result + G.B + Box.Stored().C + Box.Pair(3).B;
  Box.SetPair(4);
  Result := Result + Box.PairSum() + SumBig(Again(1)) + Early(-1).C + Early(5).A;
  Box.Free();
end;

function Virtuals(): Int64;
var
  B: TBox;
  R: TBig;
begin
  B := TBox2.Create();
  R := B.Scale(2);
  Result := R.A;
  B.Free();
  B := TBox.Create();
  R := B.Scale(2);
  Result := Result + R.A;
  B.Free();
end;

var
  VB: TBig;
  VP: TPair;
begin
  WriteLn(Use(10));
  IntoVar(VB, VP);
  WriteLn(VB.A, ' ', VB.C, ' ', VP.A, ' ', VP.B);
  IntoGlobal();
  WriteLn(GBig.B, ' ', GPair.A, ' ', GPair.B);
  WriteLn(SelfFed());
  WriteLn(Virtuals());
end.
