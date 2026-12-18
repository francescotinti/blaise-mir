program ownclos;
{ A closure and a 'procedure of object' value kept in a field of an object
  that a call returned (a list's element): given a value, cleared, compared
  with nil and called. }
uses
  Generics.Collections;
type
  TProc = reference to procedure;
  TEvt = procedure(A: Int) of object;
  TEntry = class
    Id: Int;
    Proc: TProc;
    Evt: TEvt;
    procedure Hit(A: Int);
  end;
  TQueue = class
    FHeap: TList<TEntry>;
    constructor Create();
    destructor Destroy(); override;
    procedure Cancel(AId: Int);
    procedure Give(AId: Int; AProc: TProc);
    function Entry(I: Int): TEntry;
    procedure Run(A: Int);
  end;
procedure TEntry.Hit(A: Int);
begin
  WriteLn('hit ', Id, ' ', A);
end;
constructor TQueue.Create();
begin
  FHeap := TList<TEntry>.Create();
end;
destructor TQueue.Destroy();
var
  I: Int;
begin
  for I := 0 to FHeap.Count - 1 do
    FHeap[I].Free();
  FHeap.Free();
  inherited Destroy();
end;
function TQueue.Entry(I: Int): TEntry;
begin
  Result := FHeap[I];
end;
procedure TQueue.Run(A: Int);
var
  I: Int;
  E: TEntry;
begin
  for I := 0 to FHeap.Count - 1 do
  begin
    if FHeap[I].Proc <> nil then
      FHeap[I].Proc();
    if FHeap[I].Evt <> nil then
      FHeap[I].Evt(A + I);
    Entry(I).Proc();
    E := FHeap[I];
    if E.Evt <> nil then
      E.Evt(A * 2);
    E.Proc();
  end;
end;
procedure TQueue.Cancel(AId: Int);
var
  I: Int;
begin
  for I := 0 to FHeap.Count - 1 do
    if FHeap[I].Id = AId then
    begin
      FHeap[I].Proc := nil;
      FHeap[I].Evt := nil;
    end;
end;
procedure TQueue.Give(AId: Int; AProc: TProc);
var
  I: Int;
  E: TEntry;
begin
  for I := 0 to FHeap.Count - 1 do
    if FHeap[I].Id = AId then
    begin
      FHeap[I].Proc := AProc;
      Entry(I).Proc := AProc;
      FHeap[I].Proc := procedure begin WriteLn('written in place ', AId); end;
      E := FHeap[I];
      FHeap[I].Evt := @E.Hit;
    end;
end;
var
  Q: TQueue;
  E: TEntry;
  N, I: Int;
begin
  Q := TQueue.Create();
  N := 0;
  for I := 1 to 3 do
  begin
    E := TEntry.Create();
    E.Id := I;
    E.Proc := procedure begin N := N + 1; WriteLn('proc ', N); end;
    Q.FHeap.Add(E);
  end;
  Q.FHeap[0].Proc();
  Q.Give(2, procedure begin N := N + 10; WriteLn('given ', N); end);
  for I := 0 to 2 do
  begin
    Q.FHeap[I].Proc();
    if Q.FHeap[I].Evt <> nil then
      Q.FHeap[I].Evt(I);
  end;
  Q.Run(40);
  Q.Cancel(2);
  Q.Cancel(3);
  for I := 0 to 2 do
    if Q.FHeap[I].Proc = nil then
      WriteLn(I, ' cancelled')
    else
      Q.FHeap[I].Proc();
  Q.Free();
  WriteLn('end ', N);
end.
