program condrecord;
uses SysUtils, Generics.Collections;
type
  TExt = record
    Oid: string;
    Data: string;
    N: Int64;
  end;
  THolder = class
    Items: TList<TExt>;
    constructor Create();
    destructor Destroy; override;
    function Find(const AOid: string; out AExt: TExt): Boolean;
    function FindData(N: Int64; out AData: string): Boolean;
    function CountUntil(const AOid: string): Int64;
  end;
constructor THolder.Create();
var
  E: TExt;
  I: Int64;
begin
  inherited Create();
  Items := TList<TExt>.Create();
  for I := 0 to 4 do
  begin
    E.Oid := 'o' + IntToStr(I);
    E.Data := 'd' + IntToStr(I * 3);
    E.N := I;
    Items.Add(E);
  end;
end;
destructor THolder.Destroy;
begin
  Items.Free();
  inherited Destroy();
end;
function THolder.Find(const AOid: string; out AExt: TExt): Boolean;
var
  I: Int64;
begin
  Result := False;
  for I := 0 to Items.Count - 1 do
    if Items[I].Oid = AOid then
    begin
      AExt := Items[I];
      Exit(True);
    end;
end;
function THolder.FindData(N: Int64; out AData: string): Boolean;
var
  I: Int64;
begin
  AData := '';
  for I := 0 to Items.Count - 1 do
    if Items[I].N = N then
    begin
      AData := Items[I].Data;
      Exit(True);
    end;
  Result := False;
end;
function THolder.CountUntil(const AOid: string): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to Items.Count - 1 do
  begin
    if Items[I].Oid = AOid then
      Break;
    if Items[I].N = 1 then
      Continue;
    Result := Result + 1;
  end;
end;
var
  H: THolder;
  E: TExt;
  S: string;
begin
  H := THolder.Create();
  if H.Find('o3', E) then
    WriteLn(E.Data, ' ', E.N);
  WriteLn(H.Find('zz', E));
  if H.FindData(2, S) then
    WriteLn(S);
  WriteLn(H.FindData(9, S));
  WriteLn(H.CountUntil('o4'), ' ', H.CountUntil('none'));
  H.Free();
end.
