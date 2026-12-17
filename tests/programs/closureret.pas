program closureret;
uses SysUtils;
type
  TFn = reference to function(X: Int64): Int64;
  TBox = class
    Fn: TFn;
    procedure SetMul(N: Int64);
    function Get(): TFn;
  end;
var
  GFn: TFn;
function Mk(N: Int64): TFn;
begin
  Result := function(X: Int64): Int64 begin Result := X * N end;
end;
function Pick(B: TBox; N: Int64): TFn;
var
  F: TFn;
begin
  if N = 0 then
  begin
    Result := B.Fn;
    Exit;
  end;
  F := Mk(N);
  Result := F;
  if N > 5 then
    Result := Mk(N + 1);
  if N > 8 then
    Result := nil;
end;
procedure TBox.SetMul(N: Int64);
begin
  Fn := Mk(N);
end;
function TBox.Get(): TFn;
begin
  Result := Fn;
end;
function Apply(F: TFn; X: Int64): Int64;
begin
  if Assigned(F) then
    Result := F(X)
  else
    Result := -1;
end;
procedure SetGlobal(N: Int64);
begin
  GFn := Mk(N);
end;
function UseArg(N: Int64): Int64;
begin
  Result := Apply(Mk(N), 3) + Apply(nil, 1);
  Mk(N + 1);
end;
function UseGet(B: TBox): Int64;
var
  F: TFn;
begin
  F := B.Get();
  Result := F(2);
  F := Pick(B, 0);
  Result := Result + F(2);
  F := Pick(B, 3);
  Result := Result + F(2);
  F := Pick(B, 7);
  Result := Result + F(2);
  F := Pick(B, 9);
  if not Assigned(F) then
    Result := Result + 1000;
end;
var
  B: TBox;
begin
  B := TBox.Create();
  B.SetMul(4);
  B.SetMul(6);
  B.Fn := Mk(5);
  SetGlobal(2);
  SetGlobal(3);
  WriteLn(GFn(10));
  WriteLn(UseArg(7));
  WriteLn(UseGet(B));
  GFn := nil;
  B.Free();
end.
