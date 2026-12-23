program weakchain;

{ [Weak] places reached through other things: a [Weak] field of the object
  an indexed property gave, tested for nil; an interface field of the
  object a [Weak] field names, called through, read into a variable and
  returned; a [Weak] interface field of the object a [Weak] field names. }

uses
  Generics.Collections;

type
  IPlatform = interface
    function Name(): string;
    procedure Tick(AId: Int64);
  end;

  ISink = interface
    procedure Key(ACode: Int64);
  end;

  TPlatform = class(TObject, IPlatform)
  public
    FName: string;
    destructor Destroy; override;
    function Name(): string;
    procedure Tick(AId: Int64);
  end;

  TApp = class
  public
    FPlatform: IPlatform;
  end;

  TSlot = class
  public
    Id: Int64;
    [Weak] Receiver: TObject;
    Active: Boolean;
  end;

  TSinkObj = class(TObject, ISink)
  public
    FTag: string;
    destructor Destroy; override;
    procedure Key(ACode: Int64);
  end;

  TSurface = class
  public
    [Weak] FSink: ISink;
  end;

  TWindow = class
  public
    [Weak] FApp: TApp;
    [Weak] FFocus: TSurface;
    FSlots: TList<TSlot>;
    constructor Create(AApp: TApp);
    destructor Destroy; override;
    function Backend(): IPlatform;
    function IsNamed(const AName: string): Boolean;
    procedure Tick(AId: Int64);
    function Live(): Int64;
    procedure Deliver(ACode: Int64);
  end;

destructor TPlatform.Destroy;
begin
  WriteLn('platform ', FName, ' gone');
  inherited Destroy();
end;

function TPlatform.Name(): string;
begin
  Result := FName;
end;

procedure TPlatform.Tick(AId: Int64);
begin
  WriteLn(FName, ' tick ', AId);
end;

destructor TSinkObj.Destroy;
begin
  WriteLn('sink ', FTag, ' gone');
  inherited Destroy();
end;

procedure TSinkObj.Key(ACode: Int64);
begin
  WriteLn(FTag, ' key ', ACode);
end;

constructor TWindow.Create(AApp: TApp);
begin
  FApp := AApp;
  FSlots := TList<TSlot>.Create();
end;

destructor TWindow.Destroy;
var
  I: Int64;
begin
  for I := 0 to FSlots.Count - 1 do
    FSlots[I].Free();
  FSlots.Free();
  inherited Destroy();
end;

function TWindow.Backend(): IPlatform;
begin
  Result := FApp.FPlatform;
end;

function TWindow.IsNamed(const AName: string): Boolean;
begin
  Result := FApp.FPlatform.Name() = AName;
end;

procedure TWindow.Tick(AId: Int64);
begin
  FApp.FPlatform.Tick(AId);
end;

function TWindow.Live(): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to FSlots.Count - 1 do
    if FSlots[I].Active and (FSlots[I].Receiver <> nil) then
      Result := Result + 1;
end;

procedure TWindow.Deliver(ACode: Int64);
var
  Sink: ISink;
begin
  if (FFocus = nil) or (FFocus.FSink = nil) then
  begin
    WriteLn('no sink for ', ACode);
    Exit;
  end;
  Sink := FFocus.FSink;
  Sink.Key(ACode);
end;

procedure Run;
var
  App: TApp;
  P: TPlatform;
  W: TWindow;
  S: TSlot;
  A, B: TObject;
  Surf: TSurface;
  SO: TSinkObj;
  Held: ISink;
  I: Int64;
begin
  App := TApp.Create();
  P := TPlatform.Create();
  P.FName := 'plat';
  App.FPlatform := P;
  P := nil;
  W := TWindow.Create(App);
  WriteLn(W.IsNamed('plat'), ' ', W.IsNamed('other'));
  W.Tick(1);
  WriteLn(W.Backend().Name());
  A := TObject.Create();
  B := TObject.Create();
  for I := 1 to 3 do
  begin
    S := TSlot.Create();
    S.Id := I;
    S.Active := I <> 2;
    if I = 1 then
      S.Receiver := A
    else
      S.Receiver := B;
    W.FSlots.Add(S);
  end;
  S := nil;
  WriteLn('live ', W.Live());
  A.Free();
  A := nil;
  WriteLn('live ', W.Live());
  B.Free();
  B := nil;
  WriteLn('live ', W.Live());
  W.Deliver(1);
  Surf := TSurface.Create();
  W.FFocus := Surf;
  W.Deliver(2);
  SO := TSinkObj.Create();
  SO.FTag := 'sink';
  Held := SO;
  SO := nil;
  Surf.FSink := Held;
  W.Deliver(3);
  Held := nil;
  W.Deliver(4);
  Surf.Free();
  Surf := nil;
  W.Deliver(5);
  W.Free();
  App.Free();
end;

begin
  Run();
end.
