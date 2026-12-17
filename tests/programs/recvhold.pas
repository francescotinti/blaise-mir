program recvhold;
uses SysUtils, Generics.Collections;
type
  TFE = array[0..11] of UInt32;
  TLimbs = array of UInt32;
  TPt = record
    X, Y: TFE;
  end;
  TMod = class
    FE: TFE;
    procedure Fill(N: UInt32);
    FR1: TLimbs;
    FBits: Int64;
    FN: Int64;
    constructor Create(ABits: Int64);
  end;
  TTask = class
    Id: Int64;
  end;
  TWorker = class
    Tasks: TList<TTask>;
    LiveCount: Int64;
    constructor Create();
  end;
var
  GW: TWorker;
  GAll: TList<TTask>;
function Small(N: UInt32): TFE;
var
  I: Int64;
begin
  for I := 0 to 11 do
    Result[I] := 0;
  Result[0] := N;
end;
function Sum(const P: TPt): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to 11 do
    Result := Result + P.X[I] + 3 * P.Y[I];
end;
function Build(): Int64;
var
  Acc: TPt;
begin
  Acc.X := Small(5);
  Acc.Y := Small(7);
  Result := Sum(Acc);
end;
procedure TMod.Fill(N: UInt32);
begin
  FE := Small(N);
end;
procedure FillVia(M: TMod; N: UInt32);
begin
  M.FE := Small(N);
end;
constructor TMod.Create(ABits: Int64);
begin
  FBits := ABits;
  FN := (ABits + 31) div 32;
  SetLength(FR1, FN);
  FR1[(FBits - 1) div 32] := UInt32(1) shl ((FBits - 1) mod 32);
end;
constructor TWorker.Create();
begin
  Tasks := TList<TTask>.Create();
end;
procedure Push(T: TTask);
begin
  T.Id := T.Id + 100;
end;
function M1(): Int64;
begin
  Result := GW.Tasks.Count;
end;
function M2(I: Int64): Int64;
begin
  Result := GW.Tasks[I].Id;
end;
procedure M3();
begin
  GAll.Add(GW.Tasks[0]);
end;
procedure M4();
begin
  GW.Tasks.Clear();
end;
procedure M5();
begin
  Push(GW.Tasks[0]);
end;
function M6(W: TWorker; I: Int64): Int64;
begin
  Result := W.Tasks[I].Id;
end;
function M7(W: TWorker): Int64;
begin
  Result := W.Tasks.Count;
  W.Tasks.Clear();
end;
type
  TOwner = class
    FW: TWorker;
    function M8(I: Int64): Int64;
  end;
function TOwner.M8(I: Int64): Int64;
begin
  Result := FW.Tasks[I].Id + FW.Tasks.Count;
  FW.Tasks.Clear();
end;
type
  TOwn2 = class
    FW: TWorker;
    FArr: array of TWorker;
    procedure A1();
    procedure A2();
    function A3(): Int64;
  end;
procedure TOwn2.A1();
begin
  FW.Tasks.Clear();
end;
procedure TOwn2.A2();
begin
  FArr[0].Tasks.Clear();
end;
function TOwn2.A3(): Int64;
begin
  Result := FW.Tasks.Count;
end;
procedure B1(const W: TWorker);
begin
  W.Tasks.Clear();
end;
procedure B2(var W: TWorker);
begin
  W.Tasks.Clear();
end;
procedure B3(W: TWorker);
var
  L: TList<TTask>;
begin
  L := W.Tasks;
  L.Clear();
  W.Tasks.Add(nil);
end;
procedure B4(const L: TList<TTask>);
begin
  L.Clear();
end;
procedure B5(var L: TList<TTask>);
begin
  L.Clear();
end;
function Migrate(): Int64;
var
  I, Moved: Int64;
begin
  Moved := 0;
  if GW <> nil then
  begin
    for I := 0 to GW.Tasks.Count - 1 do
    begin
      GAll.Add(GW.Tasks[I]);
      Push(GW.Tasks[I]);
      Moved := Moved + 1;
    end;
    GW.Tasks.Clear();
    GW.LiveCount := 0;
    GW := nil;
  end;
  Result := Moved;
end;
var
  M: TMod;
  T: TTask;
begin
  WriteLn(Build());
  M := TMod.Create(70);
  WriteLn(M.FR1[2], ' ', Length(M.FR1));
  M.Fill(9);
  WriteLn(M.FE[0], M.FE[11]);
  FillVia(M, 4);
  WriteLn(M.FE[0], M.FE[1]);
  M.Free();
  GAll := TList<TTask>.Create();
  GW := TWorker.Create();
  T := TTask.Create();
  GW.Tasks.Add(T);
  GW.Tasks.Add(TTask.Create());
  T := nil;
  WriteLn(Migrate(), ' ', GAll.Count, ' ', GAll[0].Id);
  GAll := nil;
end.
