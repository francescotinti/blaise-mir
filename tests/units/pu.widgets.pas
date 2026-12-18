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
  public
    destructor Destroy(); override;
    property Text: string read FText write SetText;
    property Count: Int read FCount write SetCount;
    property Owner: TObject read FOwner write SetOwner;
  end;
  TEdit = class(TEditor)
  end;
implementation
procedure TEditor.SetText(const AValue: string);
begin
  FText := AValue;
  Inc(FCount);
  WriteLn('set ', AValue, ' ', FCount);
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
