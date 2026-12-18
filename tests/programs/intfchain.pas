program intfchain;
{ A call through the interface another call returns, and through the one
  that one returns; a weak interface field compared, called through and
  given a value; two interface parameters. }
type
  ISink = interface
    procedure Focus(A: Boolean);
    function Name(): string;
  end;
  IClip = interface
    procedure SetText(const S: string);
    function GetText(): string;
  end;
  IBackend = interface
    function Clipboard(AKind: Int): IClip;
    procedure StopTimer(AId: Int);
  end;
  TSink = class(TObject, ISink)
    procedure Focus(A: Boolean);
    function Name(): string;
    destructor Destroy(); override;
  end;
  TClip = class(TObject, IClip)
    FText: string;
    procedure SetText(const S: string);
    function GetText(): string;
  end;
  TBackend = class(TObject, IBackend)
    FClip: IClip;
    constructor Create();
    function Clipboard(AKind: Int): IClip;
    procedure StopTimer(AId: Int);
  end;
  TWindow = class
    [Weak] FSink: ISink;
    FBackend: IBackend;
    function Backend(): IBackend;
    procedure InjectFocus(A: Boolean);
    procedure Copy(const S: string);
    function Pasted(): string;
    procedure Stop();
    procedure SetSink(ASink: ISink);
    procedure ClearSink();
  end;
procedure TSink.Focus(A: Boolean);
begin
  WriteLn('focus ', A);
end;
function TSink.Name(): string;
begin
  Result := 'sink';
end;
destructor TSink.Destroy();
begin
  WriteLn('sink gone');
  inherited Destroy();
end;
procedure TClip.SetText(const S: string);
begin
  FText := S;
end;
function TClip.GetText(): string;
begin
  Result := FText;
end;
constructor TBackend.Create();
begin
  FClip := TClip.Create();
end;
function TBackend.Clipboard(AKind: Int): IClip;
begin
  Result := FClip;
end;
procedure TBackend.StopTimer(AId: Int);
begin
  WriteLn('stop ', AId);
end;
function TWindow.Backend(): IBackend;
begin
  Result := FBackend;
end;
procedure TWindow.InjectFocus(A: Boolean);
begin
  if FSink <> nil then
    FSink.Focus(A)
  else
    WriteLn('no sink');
  if FSink = nil then
    WriteLn('nil');
end;
procedure TWindow.Copy(const S: string);
begin
  Backend().Clipboard(1).SetText(S + '!');
end;
function TWindow.Pasted(): string;
begin
  Result := Backend().Clipboard(1).GetText();
end;
procedure TWindow.Stop();
begin
  Backend().StopTimer(7);
end;
procedure TWindow.SetSink(ASink: ISink);
begin
  FSink := ASink;
end;
procedure TWindow.ClearSink();
begin
  FSink := nil;
end;
procedure Both(ASink: ISink; AClip: IClip; N: Int);
begin
  AClip.SetText(ASink.Name() + ' ' + AClip.GetText());
  WriteLn(N, ' ', AClip.GetText());
end;
var
  W: TWindow;
  S: ISink;
  C: IClip;
begin
  W := TWindow.Create();
  W.FBackend := TBackend.Create();
  W.InjectFocus(True);
  S := TSink.Create();
  W.FSink := S;
  W.InjectFocus(False);
  W.ClearSink();
  W.InjectFocus(True);
  W.SetSink(S);
  W.InjectFocus(True);
  W.Copy('text');
  WriteLn(W.Pasted());
  W.Stop();
  C := W.Backend().Clipboard(0);
  Both(S, C, 3);
  S := nil;
  W.InjectFocus(True);
  C := nil;
  W.Free();
end.
