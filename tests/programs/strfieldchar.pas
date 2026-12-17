program strfieldchar;
uses SysUtils;
type
  TBuf = class
    FS: string;
    FN: Int64;
    constructor Create(const S: string);
    procedure Dec2();
  end;
constructor TBuf.Create(const S: string);
begin
  FS := Copy(S, 0, Length(S));
  FN := Length(FS);
end;
procedure TBuf.Dec2();
var
  I, B, Borrow: Int64;
begin
  Borrow := 2;
  I := Length(FS) - 1;
  while (Borrow > 0) and (I >= 0) do
  begin
    B := Byte(FS[I]) - Borrow;
    if B < 0 then
    begin
      FS[I] := Byte(B + 256);
      Borrow := 1;
    end
    else
    begin
      FS[I] := Byte(B);
      Borrow := 0;
    end;
    I := I - 1;
  end;
end;
procedure Poke(T: TBuf; I: Int64; C: Byte);
begin
  T.FS[I] := C;
end;
var
  T: TBuf;
  Keep: string;
begin
  T := TBuf.Create('abc');
  Keep := T.FS;
  T.Dec2();
  Poke(T, 0, 122);
  WriteLn(T.FS, ' ', Keep);
  T.Free();
end.
