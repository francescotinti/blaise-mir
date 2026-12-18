program propunit;
{ A property written through its setter, or read through its getter, when
  the accessor is declared in a unit this one does not use: upstream keeps
  its own lowering of the access there (for a write: the value first, then
  the receiver, then the call). }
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
  { getters }
  if B.Replacement.Visible then
    WriteLn('visible');
  if not FBar.Field().Visible then
    WriteLn('hidden');
  WriteLn(B.Replacement.TextLength + 1);
  WriteLn(B.Replacement.Title);
  WriteLn(FBar.Replacement.Title + '!');
  WriteLn(B.Fresh().Title);
  WriteLn(B.Fresh().TextLength);
  N := 0;
  while (N < 3) and B.Replacement.Visible do
    N := N + 1;
  WriteLn(N);
  WriteLn(B.Replacement.Peer.Title);
  B.Replacement.Peer.Text := B.Replacement.Peer.Title;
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
