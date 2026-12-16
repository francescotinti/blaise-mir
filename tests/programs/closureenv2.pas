program closureenv2;
uses SysUtils;
type
  TAct = reference to procedure(X: Int64);
  TBox = class
    V: Int64;
    destructor Destroy; override;
  end;
  TRun = class
    FBase: Int64;
    function Go(N: Int64; B: TBox; S: string; W: Int32): Int64;
  end;
destructor TBox.Destroy;
begin
  WriteLn('box gone ', V);
  inherited Destroy();
end;
procedure Each(N: Int64; A: TAct);
var
  I: Int64;
begin
  for I := 1 to N do
    A(I);
end;
function TRun.Go(N: Int64; B: TBox; S: string; W: Int32): Int64;
var
  Tot: Int64;
  L: TBox;
  Plain: Int64;
begin
  Tot := 0;
  Plain := 7;
  L := TBox.Create();
  L.V := 100;
  Each(N, procedure(X: Int64)
    begin
      Tot := Tot + X + B.V + L.V + Length(S) + W + FBase;
      S := S + 'x';
      B.V := B.V + 1;
    end);
  Each(2, procedure(X: Int64)
    begin
      Tot := Tot + 1000 * X;
      L := TBox.Create();
      L.V := 200 + X;
    end);
  Result := Tot + Plain + Length(S);
end;
var
  R: TRun;
  B: TBox;
begin
  R := TRun.Create();
  R.FBase := 5;
  B := TBox.Create();
  B.V := 1;
  WriteLn(R.Go(3, B, 'ab', 4));
  WriteLn(B.V);
  B.Free();
  R.Free();
end.
