program closfld;

{ A closure kept in a field of an object a call returns: written, read,
  called.  Assigned() of what a call returns. }

uses SysUtils, Generics.Collections;

type
  TProc = reference to procedure();

  TItem = class
  private
    FAction: TProc;
    FText: string;
  public
    property Action: TProc read FAction write FAction;
    property Text: string read FText write FText;
  end;

  TMenu = class
  public
    FItems: TList<TItem>;
    constructor Create();
    destructor Destroy; override;
    function Add(const AText: string): TItem;
    function Item(AIndex: Int64): TItem;
  end;

  TPopup = class
  public
    FMenu: TMenu;
    property Menu: TMenu read FMenu;
  end;

  TBackend = class
  public
    FName: string;
  end;

  TCombo = class
  public
    FIndex: Int64;
    function SelectAction(AIndex: Int64): TProc;
    procedure Fill(AMenu: TMenu);
  end;

  TUtils = class
  public
    static function Backend(): TBackend;
    static function Fresh(): TBackend;
  end;

var
  GBackend: TBackend;

constructor TMenu.Create();
begin
  FItems := TList<TItem>.Create();
end;

destructor TMenu.Destroy;
var
  I: Int64;
begin
  for I := 0 to FItems.Count - 1 do
    FItems[I].Free();
  FItems.Free();
  inherited Destroy();
end;

function TMenu.Add(const AText: string): TItem;
begin
  Result := TItem.Create();
  Result.Text := AText;
  FItems.Add(Result);
end;

function TMenu.Item(AIndex: Int64): TItem;
begin
  Result := FItems[AIndex];
end;

function TCombo.SelectAction(AIndex: Int64): TProc;
begin
  Result := procedure()
    begin
      FIndex := AIndex;
      WriteLn('selected ', AIndex);
    end;
end;

procedure TCombo.Fill(AMenu: TMenu);
var
  I: Int64;
begin
  for I := 0 to AMenu.FItems.Count - 1 do
    AMenu.Item(I).Action := SelectAction(I);
end;

static function TUtils.Backend(): TBackend;
begin
  Result := GBackend;
end;

static function TUtils.Fresh(): TBackend;
begin
  Result := TBackend.Create();
  Result.FName := 'fresh';
end;

procedure Run;
var
  M: TMenu;
  P: TPopup;
  C: TCombo;
  Choose: TProc;
begin
  M := TMenu.Create();
  M.Add('one');
  M.Add('two');
  M.Add('three');
  C := TCombo.Create();
  C.Fill(M);
  P := TPopup.Create();
  P.FMenu := M;
  Choose := P.Menu.Item(1).Action;
  Choose();
  WriteLn(C.FIndex);
  Choose := M.Item(2).Action;
  Choose();
  WriteLn(C.FIndex, ' ', M.Item(0).Text);
  M.Item(0).Action := nil;
  WriteLn(Assigned(M.Item(0).Action), ' ', Assigned(M.Item(1).Action));
  if Assigned(TUtils.Backend()) then
    WriteLn('a backend')
  else
    WriteLn('no backend');
  GBackend := TBackend.Create();
  if Assigned(TUtils.Backend()) then
    WriteLn('a backend')
  else
    WriteLn('no backend');
  if Assigned(TUtils.Fresh()) then
    WriteLn('fresh');
  GBackend.Free();
  GBackend := nil;
  Choose := nil;
  P.Free();
  M.Free();
  C.Free();
end;

begin
  Run();
end.
