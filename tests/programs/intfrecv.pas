program intfrecv;

{ A record a method returns through an interface, when the interface is
  itself what a call returns; an interface a call returns tested with is
  and against nil; Supports with two arguments. }

uses SysUtils;

type
  TSettings = record
    BlinkMs: Int32;
    Wheel: Int32;
    Theme: string;
  end;

  TSmall = record
    A, B: Int32;
  end;

  IBackend = interface
    function Settings(): TSettings;
    function Small(): TSmall;
  end;

  IMarker = interface
    procedure Mark();
  end;

  TBackend = class(TObject, IBackend)
  public
    destructor Destroy; override;
    function Settings(): TSettings;
    function Small(): TSmall;
  end;

  TOther = class(TObject, IBackend, IMarker)
  public
    function Settings(): TSettings;
    function Small(): TSmall;
    procedure Mark();
  end;

  TWindow = class
  public
    FBackend: IBackend;
    FNext: TWindow;
    function Backend(): IBackend;
    function Blink(): Int32;
    function Theme(): string;
    function SmallSum(): Int32;
    function FirstMarked(): TWindow;
  end;

destructor TBackend.Destroy;
begin
  WriteLn('backend gone');
end;

function TBackend.Settings(): TSettings;
begin
  Result.BlinkMs := 500;
  Result.Wheel := 3;
  Result.Theme := 'dark' + IntToStr(1);
end;

function TBackend.Small(): TSmall;
begin
  Result.A := 4;
  Result.B := 5;
end;

function TOther.Settings(): TSettings;
begin
  Result.BlinkMs := 0;
  Result.Wheel := 1;
  Result.Theme := 'light';
end;

function TOther.Small(): TSmall;
begin
  Result.A := 1;
  Result.B := 1;
end;

procedure TOther.Mark();
begin
end;

function TWindow.Backend(): IBackend;
begin
  Result := FBackend;
end;

function TWindow.Blink(): Int32;
var
  Ms: Int32;
begin
  Ms := Backend().Settings().BlinkMs;
  if Ms <= 0 then
    Exit(-1);
  Result := Ms + Backend().Settings().Wheel;
end;

function TWindow.Theme(): string;
begin
  Result := Backend().Settings().Theme;
end;

function TWindow.SmallSum(): Int32;
begin
  Result := Backend().Small().A + Backend().Small().B;
end;

function TWindow.FirstMarked(): TWindow;
begin
  Result := Self;
  while (Result <> nil) and not (Supports(Result.FBackend, IMarker) and (Result.Blink() < 0)) do
    Result := Result.FNext;
end;

function Pick(N: Int64): IBackend;
begin
  if N = 0 then
    Exit(nil);
  if N = 1 then
    Result := TBackend.Create()
  else
    Result := TOther.Create();
end;

procedure Check(const AWhat: string; AOk: Boolean);
begin
  WriteLn(AWhat, ' ', AOk);
end;

procedure Run;
var
  W, V: TWindow;
begin
  W := TWindow.Create();
  W.FBackend := TBackend.Create();
  WriteLn(W.Blink(), ' ', W.Theme(), ' ', W.SmallSum());
  Check('first', Pick(1) is TBackend);
  Check('other', Pick(2) is TBackend);
  Check('none', Pick(0) = nil);
  Check('some', Pick(2) = nil);
  V := TWindow.Create();
  V.FBackend := TOther.Create();
  W.FNext := V;
  WriteLn(W.FirstMarked() = V, ' ', V.FirstMarked() = V, ' ', V.Blink());
  W.FNext := nil;
  V.Free();
  W.Free();
end;

begin
  Run();
end.
