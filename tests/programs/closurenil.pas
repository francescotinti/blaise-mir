program closurenil;
uses SysUtils;
type
  TProc = reference to procedure;
  TFn = reference to function(X: Int64): Int64;
  TBox = class
    Proc: TProc;
    Fn: TFn;
  end;
var
  GReady: TProc;
  GCalls: Int64;
procedure SetReady(AHook: TProc);
begin
  GReady := AHook;
end;
procedure Notify(B: TBox);
begin
  if (B <> nil) and (GReady <> nil) then
    GReady();
  if GReady = nil then
    WriteLn('no hook');
end;
function RunBox(B: TBox; X: Int64): Int64;
begin
  B.Proc();
  Result := B.Fn(X) + 1;
  if B.Fn <> nil then
    Result := Result + B.Fn(X + 1);
end;
function Mk(N: Int64): TFn;
begin
  Result := function(X: Int64): Int64 begin Result := X * N end;
end;
function UseMk(N: Int64): Int64;
var
  F: TFn;
begin
  F := Mk(N);
  Result := F(3);
  F := Mk(N + 1);
  Result := Result + F(3);
end;
var
  B: TBox;
begin
  SetReady(procedure begin GCalls := GCalls + 1 end);
  B := TBox.Create();
  Notify(B);
  Notify(nil);
  SetReady(nil);
  Notify(B);
  B.Proc := procedure begin WriteLn('box proc ', GCalls) end;
  B.Fn := Mk(5);
  WriteLn(RunBox(B, 2));
  WriteLn(UseMk(2));
  B.Free();
end.
