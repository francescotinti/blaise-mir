program stringpin;
uses SysUtils;
type
  TBox = class
    FName: string;
    procedure Run();
    procedure Kill(const S: string);
  end;
var
  G: string;
procedure Kill(const S: string);
begin
  G := 'other' + IntToStr(Length(S));
  WriteLn(S, ' ', Length(S));
end;
procedure KillVal(S: string);
begin
  G := 'another' + IntToStr(Length(S));
  WriteLn(S, ' ', Length(S));
end;
procedure Both(const S: string; var T: string);
begin
  T := 'changed' + IntToStr(Length(S));
  WriteLn(S, ' ', T);
end;
procedure TBox.Kill(const S: string);
begin
  FName := 'gone' + IntToStr(Length(S));
  WriteLn(S, ' ', FName);
end;
procedure TBox.Run();
begin
  Kill(FName);
  Self.Kill(FName);
end;
procedure ViaVar(var V: string);
begin
  Kill(V);
end;
procedure Local();
var
  L: string;
begin
  L := 'local' + IntToStr(7);
  Both(L, L);
  WriteLn(L);
end;
var
  B: TBox;
begin
  G := 'global' + IntToStr(1);
  Kill(G);
  KillVal(G);
  ViaVar(G);
  B := TBox.Create();
  B.FName := 'field' + IntToStr(2);
  B.Run();
  B.Kill(B.FName);
  Local();
  B.Free();
end.
