program threadvars;

{ Thread variables holding plain values: each thread has its own, at a
  fixed place in its block. }

uses
  SysUtils, Classes;

type
  TWorker = class(TThread)
    FSeed: Int64;
    FSeen: Int64;
    FMine: Boolean;
    procedure Execute; override;
  end;

threadvar
  GDepth: Int64;
  GOwner: Pointer;
  GFlag: Boolean;

var
  GTotal: Int64;

procedure Enter(AOwner: Pointer);
begin
  GDepth := GDepth + 1;
  GOwner := AOwner;
  GFlag := GDepth > 1;
end;

function Depth(): Int64;
begin
  Result := GDepth;
end;

function IsOwner(AOwner: Pointer): Boolean;
begin
  Result := (GOwner <> nil) and (GOwner = AOwner);
end;

function Nested(): Boolean;
begin
  Result := GFlag;
end;

procedure Leave();
begin
  GDepth := GDepth - 1;
  if GDepth = 0 then
    GOwner := nil;
end;

procedure TWorker.Execute;
var
  I: Int64;
begin
  { starts at zero in a new thread, whatever the main thread holds }
  FSeen := Depth() * 1000;
  for I := 1 to FSeed do
    Enter(Pointer(Self));
  FSeen := FSeen + Depth();
  FMine := IsOwner(Pointer(Self)) and Nested();
  for I := 1 to FSeed do
    Leave();
  FSeen := FSeen * 10 + Depth();
end;

var
  A, B: TWorker;
begin
  Enter(Pointer(GTotal));
  Enter(nil);
  Enter(nil);
  WriteLn(Depth(), ' ', Nested(), ' ', IsOwner(nil));
  A := TWorker.Create(True);
  A.FSeed := 5;
  B := TWorker.Create(True);
  B.FSeed := 2;
  A.Start();
  B.Start();
  A.WaitFor();
  B.WaitFor();
  WriteLn(A.FSeen, ' ', A.FMine, ' ', B.FSeen, ' ', B.FMine);
  { the main thread's are untouched }
  WriteLn(Depth());
  Leave();
  Leave();
  Leave();
  WriteLn(Depth(), ' ', IsOwner(nil));
  A.Free();
  B.Free();
end.
