program builtins6;
uses SysUtils;
type
  TBase = class
  end;
  TBaseClass = class of TBase;
  TBlk = class
    FBlock: array[0..15] of Byte;
    function Sum(): Int64;
    procedure Fill(V: Byte);
  end;
function TBlk.Sum(): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to 15 do
    Result := Result + FBlock[I];
end;
procedure TBlk.Fill(V: Byte);
var
  Pad: array[0..7] of Byte;
  N: Int32;
begin
  FillByte(Self.FBlock, SizeOf(Self.FBlock), V);
  FillByte(Pad, SizeOf(Pad), 3);
  N := 4;
  Move(Pad[0], FBlock[2], N);
  Move(Pad[0], FBlock[8], 2);
end;
function AsPtr(C: TBaseClass; O: TBase): Boolean;
var
  P, Q: Pointer;
begin
  P := Pointer(C);
  Q := Pointer(O);
  Result := (P <> nil) and (Q <> nil) and (P <> Q);
end;
function Narrow(AArg: Pointer; B: Int64): Int64;
var
  Id: Int32;
begin
  Id := Int32(AArg);
  Result := Id + Int32(B);
end;
function Txt(D: Float64; N: Int64): string;
begin
  Result := DoubleToStr(D) + ' ' + DoubleToStr(N * 0.5);
end;
var
  B: TBlk;
  O: TBase;
  T: string;
begin
  B := TBlk.Create();
  B.Fill(9);
  WriteLn(B.Sum());
  O := TBase.Create();
  WriteLn(AsPtr(TBase, O), ' ', Narrow(Pointer(123456789012), 5000000000));
  WriteLn(Txt(1.25, 7));
  Sleep(1);
  T := GetTempFileName('', 'abc');
  WriteLn(Length(T) > 0);
  O.Free();
  B.Free();
end.
