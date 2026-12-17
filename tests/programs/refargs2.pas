program refargs2;
uses SysUtils;
type
  TPt = record
    X, Y: Int64;
  end;
  TParam = record
    Key: PChar;
    Kind: UInt32;
    Size: Int64;
  end;
  TRunMethod = procedure of object;
  TCase = class
    FHits: Int64;
    procedure RunTest();
  published
    procedure Hit();
  end;
  TTask = class
    FId: Int64;
  end;
  TReact = class
    FSum: Int64;
    procedure Add(A: Int64; P: Pointer);
  end;
var
  GBase: TPt;
  GTask: TTask;
  GSeen: Int64;
function Decode(const S: string; out P: TPt): Boolean;
begin
  P.X := Length(S);
  P.Y := P.X * 2;
  Result := P.X > 0;
end;
procedure InitBase();
begin
  if not Decode('abc' + IntToStr(1), GBase) then
    WriteLn('bad');
end;
procedure SetParam(var AParam: TParam; AKey: PChar; AKind: UInt32; ASize: Int64);
begin
  AParam.Key := AKey;
  AParam.Kind := AKind;
  AParam.Size := ASize;
end;
function Fill(): Int64;
var
  Params: array[0..3] of TParam;
  Dyn: array of TParam;
  N: Int64;
begin
  N := 0;
  SetParam(Params[N], PChar('a'), 1, 10);
  N := N + 1;
  SetParam(Params[N], nil, 2, 20);
  SetLength(Dyn, 2);
  SetParam(Dyn[1], nil, 3, 30);
  Result := Params[0].Size + Params[1].Size + Dyn[1].Size + Params[1].Kind;
end;
procedure TCase.Hit();
begin
  FHits := FHits + 1;
end;
procedure TCase.RunTest();
var
  M: TMethod;
  Run: TRunMethod;
  Nm: string;
begin
  Nm := 'Hi' + 't';
  M.Code := MethodAddress(Self, Nm);
  M.Data := Self;
  if M.Code <> nil then
  begin
    Run := TRunMethod(M);
    Run();
  end;
end;
function CurrentTask(): TTask;
begin
  Result := GTask;
end;
procedure Note(A: Int64; P: Pointer);
begin
  if P <> nil then
    GSeen := GSeen + A;
end;
procedure TReact.Add(A: Int64; P: Pointer);
var
  I: Int64;
begin
  for I := 1 to A do
    if P <> nil then
      FSum := FSum + I;
  WriteLn('add ', FSum);
end;
procedure Reader();
var
  R: TReact;
  P: Pointer;
begin
  R := TReact.Create();
  R.Add(5, Pointer(CurrentTask()));
  P := Pointer(CurrentTask());
  R.Add(2, P);
  Note(5, Pointer(CurrentTask()));
  R.Free();
end;
function Hosts(N: Int64): array of Int64;
begin
  SetLength(Result, N);
end;
function CountHosts(): Int64;
begin
  Result := Length(Hosts(3)) + Length(Hosts(0));
end;
var
  C: TCase;
begin
  InitBase();
  WriteLn(GBase.X, ' ', GBase.Y);
  WriteLn(Fill());
  C := TCase.Create();
  C.RunTest();
  WriteLn(C.FHits);
  C.Free();
  GTask := TTask.Create();
  Reader();
  WriteLn(GSeen);
  WriteLn(CountHosts());
  GTask := nil;
end.
