program weakintf;

{ An interface field marked [Weak]: read into a variable, compared with nil,
  called through. }

type
  ISink = interface
    procedure Key(ACode: Int64);
    function Name(): string;
  end;

  TSink = class(TObject, ISink)
  public
    FName: string;
    destructor Destroy; override;
    procedure Key(ACode: Int64);
    function Name(): string;
  end;

  TWin = class
  public
    [Weak] FSink: ISink;
    FId: Int64;
    procedure Attach(ASink: ISink);
  end;

  TPlatform = class
  public
    FFocus: TWin;
    procedure Deliver(ACode: Int64);
    function HasSink(): Boolean;
  end;

destructor TSink.Destroy;
begin
  WriteLn(FName, ' gone');
  inherited Destroy();
end;

procedure TSink.Key(ACode: Int64);
begin
  WriteLn(FName, ' key ', ACode);
end;

function TSink.Name(): string;
begin
  Result := FName;
end;

procedure TWin.Attach(ASink: ISink);
begin
  FSink := ASink;
end;

procedure TPlatform.Deliver(ACode: Int64);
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
  WriteLn(Sink.Name());
end;

function TPlatform.HasSink(): Boolean;
begin
  Result := (FFocus <> nil) and (FFocus.FSink <> nil);
end;

procedure Run;
var
  P: TPlatform;
  W: TWin;
  S: ISink;
  O: TSink;
begin
  P := TPlatform.Create();
  P.Deliver(1);
  W := TWin.Create();
  P.FFocus := W;
  P.Deliver(2);
  O := TSink.Create();
  O.FName := 'sink';
  S := O;
  O := nil;
  W.Attach(S);
  WriteLn(P.HasSink());
  P.Deliver(3);
  S := nil;
  WriteLn(P.HasSink());
  P.Deliver(4);
  P.FFocus := nil;
  W.Free();
  P.Free();
end;

begin
  Run();
end.
