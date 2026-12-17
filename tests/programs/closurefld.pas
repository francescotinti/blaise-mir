program closurefld;
type
  TFn = reference to function(X: Int64): Int64;
  TBox = class
    Fn: TFn;
    Other: TBox;
  end;
function Mk(N: Int64): TFn;
begin
  Result := function(X: Int64): Int64 begin Result := X * N end;
end;
procedure SetVia(B: TBox; N: Int64);
begin
  B.Fn := Mk(N);
  B.Other.Fn := Mk(N + 1);
end;
function CallVia(B: TBox; N: Int64): Int64;
begin
  Result := B.Fn(N) + B.Other.Fn(N);
  if B.Fn = nil then
    Result := 0;
end;
var
  B: TBox;
begin
  B := TBox.Create();
  B.Other := TBox.Create();
  SetVia(B, 2);
  SetVia(B, 3);
  WriteLn(CallVia(B, 5));
  B.Other.Fn := nil;
  B.Fn := nil;
  B.Other := nil;
  B.Free();
end.
