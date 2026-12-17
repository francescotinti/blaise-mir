program intfplaces;
uses SysUtils;
type
  IHandler = interface
    function Handle(N: Int64): Int64;
    procedure Note(const S: string);
  end;
  TH = class(TObject, IHandler)
    K: Int64;
    function Handle(N: Int64): Int64;
    procedure Note(const S: string);
    destructor Destroy; override;
  end;
  TSrv = class
    FH: IHandler;
    FOther: IHandler;
    constructor Create(const H: IHandler);
    destructor Destroy; override;
    procedure Serve(const H: IHandler);
    procedure Swap();
    function Run(N: Int64): Int64;
    function Has(): Boolean;
    procedure Tell(const S: string);
    procedure Drop();
    procedure Make(K: Int64);
  end;
var
  GHandler: IHandler;
  GSrv: TSrv;
function TH.Handle(N: Int64): Int64;
begin
  Result := N + K;
end;
procedure TH.Note(const S: string);
begin
  WriteLn('note ', K, ' ', S);
end;
destructor TH.Destroy;
begin
  WriteLn('free ', K);
  inherited Destroy();
end;
function NewH(K: Int64): IHandler;
var
  T: TH;
begin
  T := TH.Create();
  T.K := K;
  Result := T;
end;
function Apply(H: IHandler; N: Int64): Int64;
begin
  Result := -5;
  if H <> nil then
    Result := H.Handle(N);
end;
function ApplyC(const H: IHandler; N: Int64): Int64;
begin
  Result := -7;
  if H <> nil then
  begin
    H.Note('c' + IntToStr(N));
    Result := H.Handle(N) * 2;
  end;
end;
constructor TSrv.Create(const H: IHandler);
begin
  inherited Create();
  FH := H;
end;
destructor TSrv.Destroy;
begin
  FH := nil;
  FOther := nil;
  inherited Destroy();
end;
procedure TSrv.Serve(const H: IHandler);
begin
  FH := H;
end;
procedure TSrv.Swap();
var
  T: IHandler;
begin
  T := FH;
  FH := FOther;
  FOther := T;
end;
function TSrv.Run(N: Int64): Int64;
begin
  Result := FH.Handle(N) + Apply(FH, N) + ApplyC(FOther, N);
end;
function TSrv.Has(): Boolean;
begin
  Result := (FH <> nil) and (FOther = nil);
end;
procedure TSrv.Tell(const S: string);
begin
  if FH <> nil then
    FH.Note(S + '!');
  if GHandler <> nil then
    GHandler.Note(S + '?');
end;
procedure TSrv.Drop();
begin
  FOther := nil;
end;
procedure TSrv.Make(K: Int64);
var
  T: TH;
begin
  T := TH.Create();
  T.K := K;
  FOther := T;
end;
procedure Setup(K: Int64);
begin
  GHandler := NewH(K);
  GSrv := TSrv.Create(GHandler);
  GSrv.Make(K + 100);
end;
function Use(N: Int64): Int64;
var
  L: IHandler;
begin
  Result := 0;
  if GHandler <> nil then
    Result := GHandler.Handle(N) + GSrv.Run(N) + Apply(GHandler, N) + ApplyC(GHandler, N);
  L := GHandler;
  if L <> nil then
    Result := Result + L.Handle(1);
  GSrv.Tell('t' + IntToStr(N));
  if GSrv.Has() then
    Result := Result + 1000;
end;
procedure Rebind(K: Int64);
var
  L: IHandler;
begin
  L := NewH(K);
  GHandler := L;
  GSrv.Serve(L);
  GSrv.Swap();
  GSrv.Swap();
end;
procedure Down();
begin
  GSrv.Drop();
  WriteLn(GSrv.Has());
  GSrv.Free();
  GSrv := nil;
  GHandler := nil;
end;
begin
  Setup(10);
  WriteLn(Use(5));
  Rebind(3);
  WriteLn(Use(6));
  GSrv.Swap();
  WriteLn(Use(7));
  GSrv.Swap();
  Down();
  WriteLn(GHandler = nil);
end.
