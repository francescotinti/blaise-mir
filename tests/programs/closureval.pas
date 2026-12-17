program closureval;
uses SysUtils;
type
  TFn = reference to function(X: Int64): Int64;
  TProc = reference to procedure;
  TBox = class
    FFn: TFn;
    FN: Int64;
    constructor Create(AFn: TFn);
    function Run(X: Int64): Int64;
    procedure Swap(AFn: TFn);
    function Has(): Boolean;
  end;
var
  GHook: TFn;
  GProc: TProc;
constructor TBox.Create(AFn: TFn);
begin
  inherited Create();
  FFn := AFn;
end;
function TBox.Run(X: Int64): Int64;
begin
  Result := FFn(X) + 1;
end;
procedure TBox.Swap(AFn: TFn);
begin
  FFn := AFn;
  FN := FN + 1;
end;
function TBox.Has(): Boolean;
begin
  Result := Assigned(FFn);
end;
procedure SetHook(AHook: TFn);
begin
  GHook := AHook;
end;
function CallHook(X: Int64): Int64;
begin
  Result := -1;
  if Assigned(GHook) then
    Result := GHook(X);
end;
function Apply(AFn: TFn; X: Int64): Int64;
begin
  Result := AFn(X) * 2;
end;
function Pass(AFn: TFn; X: Int64): Int64;
var
  L: TFn;
begin
  L := AFn;
  Result := Apply(AFn, X) + Apply(L, X + 1);
end;
procedure SetProc(AProc: TProc);
begin
  GProc := AProc;
end;
procedure RunProc();
begin
  if Assigned(GProc) then
    GProc();
  GProc := nil;
end;
function MakeAdder(N: Int64): TFn;
begin
  Result := function(X: Int64): Int64 begin Result := X + N end;
end;
var
  B: TBox;
  F: TFn;
  K: Int64;
begin
  K := 5;
  F := MakeAdder(10);
  B := TBox.Create(F);
  WriteLn(B.Run(1), ' ', B.Has());
  B.Swap(function(X: Int64): Int64 begin Result := X * K end);
  WriteLn(B.Run(3));
  SetHook(F);
  WriteLn(CallHook(2), ' ', Pass(F, 4));
  SetHook(nil);
  WriteLn(CallHook(2));
  SetProc(procedure begin WriteLn('proc ', K) end);
  RunProc();
  RunProc();
  B.Free();
end.
