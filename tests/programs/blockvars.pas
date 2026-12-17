program blockvars;
uses SysUtils;
type
  TFn = reference to function(X: Int64): Int64;
  THold = class
    Fn: TFn;
  end;
  TPt = record
    X, Y: Int64;
  end;
procedure Plain(N: Int64);
var
  I, Sum: Int64;
begin
  Sum := 0;
  for I := 1 to N do
  begin
    var Sq: Int64 := I * I;
    var Tag: string := 's' + IntToStr(Sq);
    var Tmp: string;
    var P: TPt;
    if I = 2 then
      Tmp := Tag + '!';
    P.X := P.X + I;
    Sum := Sum + Sq + Length(Tag) + Length(Tmp) + P.X;
  end;
  WriteLn(Sum);
end;
procedure Keep(N: Int64);
var
  Hs: array[0..2] of THold;
  H: THold;
  I, Sum: Int64;
begin
  for I := 0 to 2 do
  begin
    var Base: Int64 := I * 10 + N;
    var Lbl: string := 'k' + IntToStr(I);
    H := THold.Create();
    Hs[I] := H;
    H.Fn := function(X: Int64): Int64
      begin
        Base := Base + 1;
        Result := Base + X + Length(Lbl);
      end;
  end;
  Sum := 0;
  for I := 0 to 2 do
  begin
    H := Hs[I];
    Sum := Sum * 100 + H.Fn(I) + H.Fn(0);
  end;
  WriteLn(Sum);
end;
begin
  Plain(3);
  Keep(1);
end.
