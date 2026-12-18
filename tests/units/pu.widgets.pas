unit pu.widgets;
interface
type
  TEditor = class
  private
    FText: string;
    FCount: Int;
    FOwner: TObject;
    procedure SetText(const AValue: string);
    procedure SetCount(AValue: Int);
    procedure SetOwner(AValue: TObject);
    function GetVisible(): Boolean;
    function GetLength(): Int;
    function GetPeer(): TEditor;
  protected
    function GetTitle(): string; virtual;
  public
    destructor Destroy(); override;
    property Text: string read FText write SetText;
    property Count: Int read FCount write SetCount;
    property Owner: TObject read FOwner write SetOwner;
    property Visible: Boolean read GetVisible;
    property TextLength: Int read GetLength;
    property Title: string read GetTitle;
    property Peer: TEditor read GetPeer;
  end;
  TEdit = class(TEditor)
  protected
    function GetTitle(): string; override;
  end;
implementation
procedure TEditor.SetText(const AValue: string);
begin
  FText := AValue;
  Inc(FCount);
  WriteLn('set ', AValue, ' ', FCount);
end;
function TEditor.GetVisible(): Boolean;
begin
  WriteLn('visible? ', FText);
  Result := FCount > 2;
end;
function TEditor.GetLength(): Int;
begin
  Result := Length(FText);
end;
function TEditor.GetPeer(): TEditor;
begin
  Result := Self;
end;
function TEditor.GetTitle(): string;
begin
  Result := 'editor ' + FText;
end;
function TEdit.GetTitle(): string;
begin
  Result := 'edit ' + FText;
end;
procedure TEditor.SetCount(AValue: Int);
begin
  FCount := AValue;
end;
procedure TEditor.SetOwner(AValue: TObject);
begin
  FOwner := AValue;
end;
destructor TEditor.Destroy();
begin
  WriteLn('editor gone ', FText);
  inherited Destroy();
end;
end.
