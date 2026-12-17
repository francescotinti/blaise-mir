program condrecord2;
uses SysUtils;
type
  TExt = record
    Oid: string;
    N: Int64;
  end;
  TKeep = class
    FE: TExt;
    function Give(): TExt;
    function Has(const AOid: string; ACount: Int64): Int64;
    property Ext: TExt read Give;
  end;
function TKeep.Give(): TExt;
begin
  Result.Oid := FE.Oid + '!';
  Result.N := FE.N;
end;
function TKeep.Has(const AOid: string; ACount: Int64): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 1 to ACount do
  begin
    if Give().Oid = AOid then
      Continue;
    Result := Result + 1;
  end;
end;
function Outer(K: TKeep; const AOid: string; ACount: Int64): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 1 to ACount do
  begin
    if K.Give().Oid = AOid then
      Continue;
    Result := Result + 1;
  end;
end;
function ViaProp(K: TKeep; const AOid: string; ACount: Int64): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 1 to ACount do
  begin
    if K.Ext.Oid = AOid then
      Continue;
    Result := Result + 1;
  end;
end;
var
  K: TKeep;
begin
  K := TKeep.Create();
  K.FE.Oid := 'a' + IntToStr(1);
  WriteLn(K.Has('a1!', 3), ' ', K.Has('zz', 3));
  WriteLn(Outer(K, 'a1!', 3), ' ', Outer(K, 'zz', 3));
  WriteLn(ViaProp(K, 'a1!', 3), ' ', ViaProp(K, 'zz', 3));
  K.Free();
end.
