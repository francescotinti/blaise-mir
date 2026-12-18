unit pu.bar;
interface
uses pu.widgets;
type
  TBar = class
  private
    FReplacement: TEdit;
  public
    constructor Create();
    destructor Destroy(); override;
    function Field(): TEdit;
    function Fresh(): TEdit;
    property Replacement: TEdit read FReplacement;
  end;
implementation
constructor TBar.Create();
begin
  FReplacement := TEdit.Create();
end;
destructor TBar.Destroy();
begin
  WriteLn('bar gone');
  inherited Destroy();
end;
function TBar.Field(): TEdit;
begin
  Result := FReplacement;
end;
function TBar.Fresh(): TEdit;
begin
  Result := TEdit.Create();
  Result.Text := 'fresh';
end;
end.
