program constrec;
uses SysUtils;
type
  TLoc = record
    Path: string;
    Line: Int;
  end;
  THist = class
    FItems: array of TLoc;
    FSeen: array of TLoc;
    procedure Add(const P: string; L: Int);
    function Back(const ACurrent: TLoc; out ATarget: TLoc): Boolean;
    function Swap(const A: TLoc; var B: TLoc): string;
  end;
function Loc(const P: string; L: Int): TLoc;
begin
  Result.Path := P;
  Result.Line := L;
end;
procedure THist.Add(const P: string; L: Int);
begin
  SetLength(FItems, Length(FItems) + 1);
  FItems[Length(FItems) - 1] := Loc(P, L);
end;
function THist.Back(const ACurrent: TLoc; out ATarget: TLoc): Boolean;
begin
  Result := Length(FItems) > 0;
  if not Result then
    Exit;
  ATarget := FItems[Length(FItems) - 1];
  SetLength(FItems, Length(FItems) - 1);
  SetLength(FSeen, Length(FSeen) + 1);
  FSeen[Length(FSeen) - 1] := ACurrent;
end;
function THist.Swap(const A: TLoc; var B: TLoc): string;
begin
  B.Path := 'x';
  B.Line := B.Line + 1;
  Result := A.Path + ':' + IntToStr(A.Line);
end;
function Plain(const A: TLoc; N: Int): string;
begin
  Result := A.Path + '/' + IntToStr(A.Line + N);
end;
var
  H: THist;
  L: TLoc;
  I: Int;
begin
  H := THist.Create();
  H.Add('/a.pas', 10);
  H.Add('/b.pas', 20);
  WriteLn(H.Back(Loc('/c.pas', 30), L), ' ', L.Path, ' ', L.Line);
  WriteLn(H.Back(L, L), ' ', L.Path, ' ', L.Line);
  WriteLn(H.Back(L, L), ' ', L.Path, ' ', L.Line);
  for I := 0 to Length(H.FSeen) - 1 do
    WriteLn('seen ', H.FSeen[I].Path, ' ', H.FSeen[I].Line);
  WriteLn(H.Swap(L, L), ' ', L.Path, ' ', L.Line);
  WriteLn(Plain(L, 5));
end.
