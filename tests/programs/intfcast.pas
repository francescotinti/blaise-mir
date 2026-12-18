program intfcast;
{ An interface cast to a class: the object behind it, borrowed; behind
  what a call returned, whose reference lasts until the statement ends. }
type
  IWin = interface
    function Title(): string;
  end;
  TWin = class(TObject, IWin)
    FTitle: string;
    constructor Create(const ATitle: string);
    destructor Destroy(); override;
    function Title(): string;
    procedure Rename(const ATitle: string);
  end;
  THolder = class
    FWin: IWin;
    function Make(const ATitle: string): IWin;
    function Field(): TWin;
    function Made(): TWin;
    procedure Direct();
  end;
constructor TWin.Create(const ATitle: string);
begin
  FTitle := ATitle;
end;
destructor TWin.Destroy();
begin
  WriteLn('gone ', FTitle);
  inherited Destroy();
end;
function TWin.Title(): string;
begin
  Result := FTitle;
end;
procedure TWin.Rename(const ATitle: string);
begin
  FTitle := ATitle;
end;
function THolder.Make(const ATitle: string): IWin;
begin
  Result := TWin.Create(ATitle);
end;
function THolder.Field(): TWin;
begin
  Result := TWin(FWin);
end;
function THolder.Made(): TWin;
begin
  Result := TWin(Make('made'));
end;
procedure THolder.Direct();
begin
  TWin(FWin).Rename('renamed');
  WriteLn(TWin(FWin).FTitle);
end;
procedure Local(AWin: IWin);
var
  W: TWin;
  O: TObject;
  L: IWin;
begin
  W := TWin(AWin);
  WriteLn(W.Title());
  L := AWin;
  O := TObject(L);
  WriteLn(O = W);
  WriteLn(TObject(AWin) = O);
end;
var
  H: THolder;
  W: TWin;
  G: IWin;
begin
  H := THolder.Create();
  H.FWin := TWin.Create('first');
  W := H.Field();
  WriteLn(W.Title());
  W := nil;
  H.Direct();
  Local(H.FWin);
  W := H.Made();
  WriteLn(W.Title());
  W := nil;
  G := H.FWin;
  W := TWin(G);
  WriteLn(W.FTitle);
  W := nil;
  G := nil;
  H.Free();
  WriteLn('end');
end.
