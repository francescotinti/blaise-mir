program intfglobal;
uses SysUtils;
type
  IHandler = interface
    function Handle(N: Int64): Int64;
  end;
  TH = class(TObject, IHandler)
    K: Int64;
    function Handle(N: Int64): Int64;
    destructor Destroy; override;
  end;
  TSrv = class
    FH: IHandler;
    procedure Serve(const H: IHandler);
    function Run(N: Int64): Int64;
  end;
var
  GHandler: IHandler;
  GSrv: TSrv;
function TH.Handle(N: Int64): Int64;
begin
  Result := N + K;
end;
destructor TH.Destroy;
begin
  WriteLn('free ', K);
  inherited Destroy();
end;
procedure TSrv.Serve(const H: IHandler);
begin
  FH := H;
end;
function TSrv.Run(N: Int64): Int64;
begin
  Result := FH.Handle(N);
end;
procedure Setup(K: Int64);
var
  T: TH;
begin
  T := TH.Create();
  T.K := K;
  GHandler := T;
  GSrv := TSrv.Create();
  GSrv.Serve(GHandler);
end;
procedure Setup2(K: Int64);
begin
  GHandler := TH.Create();
end;
function Use(N: Int64): Int64;
begin
  Result := 0;
  if GHandler <> nil then
    Result := GHandler.Handle(N) + GSrv.Run(N);
  if GHandler = nil then
    Result := -1;
end;
procedure Down();
begin
  GSrv.Free();
  GSrv := nil;
  GHandler := nil;
end;
begin
  WriteLn(Use(1));
  Setup(10);
  WriteLn(Use(5));
  Setup2(3);
  WriteLn(Use(6));
  Down();
  WriteLn(Use(7));
end.
