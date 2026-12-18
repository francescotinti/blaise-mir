program propunit;
{ A property written through its setter when the setter is declared in a
  unit this one does not use: upstream keeps its own lowering of the write there (the
  value first, then the receiver, then the call). }
uses SysUtils, pu.bar;
type
  TTests = class
    FBar: TBar;
    procedure Run();
  end;
function Twice(const S: string): string;
begin
  Result := S + S;
end;
procedure TTests.Run();
var
  B: TBar;
  N: Int;
begin
  FBar.Replacement.Text := 'X';
  FBar.Replacement.Text := FBar.Replacement.Text + 'Y';
  FBar.Replacement.Text := Twice('ab');
  FBar.Field().Text := 'Z';
  FBar.Replacement.Count := 10;
  B := FBar;
  B.Replacement.Text := 'local';
  N := 3;
  B.Replacement.Count := B.Replacement.Count + N;
  B.Replacement.Owner := B;
  B.Replacement.Owner := nil;
  B.Fresh().Text := 'on a fresh one';
  WriteLn(B.Replacement.Text, ' ', B.Replacement.Count);
end;
var
  T: TTests;
  G: TBar;
begin
  T := TTests.Create();
  T.FBar := TBar.Create();
  T.Run();
  G := T.FBar;
  G.Replacement.Text := 'global';
  T.FBar.Replacement.Text := IntToStr(42);
  WriteLn(G.Replacement.Text);
  G.Replacement.Free();
  G := nil;
  T.FBar.Free();
  T.Free();
end.
