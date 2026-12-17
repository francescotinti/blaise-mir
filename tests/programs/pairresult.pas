program pairresult;
uses SysUtils;
type
  TPair = record
    A, B: Int64;
  end;
  TMix = record
    A: Int32;
    B: Byte;
    C: Int64;
  end;
  TKeep = class
    FP: TPair;
    function Get(): TPair;
    procedure Put(const P: TPair);
  end;
function Mk(X, Y: Int64): TPair;
begin
  Result.A := X;
  Result.B := Y;
end;
function Mix(X: Int32): TMix;
begin
  Result.A := X;
  Result.B := 7;
  Result.C := X * 2;
end;
function TKeep.Get(): TPair;
begin
  Result := FP;
end;
procedure TKeep.Put(const P: TPair);
begin
  FP := P;
end;
function Twice(P: TPair): TPair;
begin
  Result := Mk(P.A * 2, P.B * 2);
end;
var
  P: TPair;
  M: TMix;
  K: TKeep;
begin
  P := Mk(3, 4);
  WriteLn(P.A, ' ', P.B);
  M := Mix(5);
  WriteLn(M.A, ' ', M.B, ' ', M.C);
  K := TKeep.Create();
  K.Put(Mk(8, 9));
  P := K.Get();
  WriteLn(P.A + P.B);
  P := Twice(K.Get());
  WriteLn(P.A, ' ', P.B);
  WriteLn(Mk(1, 2).B);
  K.Free();
end.
