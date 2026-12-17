program closureval2;
uses SysUtils;
type
  TFn = reference to function(X: Int64): Int64;
  TBox = class
    FFn: TFn;
    FOther: TBox;
    function ViaApply(X: Int64): Int64;
    procedure Take(K: Int64);
    procedure Clear();
    procedure CopyFrom(B: TBox);
    procedure Fire();
  end;
  TProc = reference to procedure;
  TRunner = class
    FProc: TProc;
    FCount: Int64;
    procedure Go();
  end;
var
  GHook: TFn;
function Apply(AFn: TFn; X: Int64): Int64;
begin
  Result := AFn(X) * 2;
end;
function TBox.ViaApply(X: Int64): Int64;
begin
  Result := Apply(FFn, X) + Apply(GHook, X);
end;
procedure TBox.Take(K: Int64);
begin
  FFn := function(X: Int64): Int64 begin Result := X + K end;
end;
procedure TBox.Clear();
begin
  FFn := nil;
end;
procedure TBox.CopyFrom(B: TBox);
begin
  FFn := B.FFn;
  GHook := FFn;
end;
procedure TBox.Fire();
begin
  FFn(100);
  if Assigned(FFn) then
    WriteLn('fired ', FFn(1));
end;
procedure TRunner.Go();
begin
  FCount := FCount + 1;
  FProc();
  if Assigned(GHook) then
    GHook(FCount);
end;
function Locals(K: Int64): Int64;
var
  L, M: TFn;
begin
  L := function(X: Int64): Int64 begin Result := X * K end;
  M := L;
  GHook := function(X: Int64): Int64 begin Result := X - K end;
  Result := L(2) + M(3) + GHook(10);
  L := GHook;
  Result := Result + L(1);
  M := nil;
  if not Assigned(M) then
    Result := Result + 1000;
end;
var
  A, B: TBox;
  R: TRunner;
begin
  WriteLn(Locals(4));
  A := TBox.Create();
  B := TBox.Create();
  A.Take(7);
  B.CopyFrom(A);
  WriteLn(B.ViaApply(1));
  B.Fire();
  R := TRunner.Create();
  R.FProc := procedure begin WriteLn('go ', R.FCount) end;
  R.Go();
  R.Go();
  R.FProc := nil;
  R.Free();
  B.Clear();
  WriteLn(Assigned(B.FFn), ' ', Assigned(A.FFn));
  GHook := nil;
  A.Free();
  B.Free();
end.
