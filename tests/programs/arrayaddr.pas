program arrayaddr;
uses SysUtils;
type
  TBuf = array[0..7] of Byte;
  THold = class
    FBlock: TBuf;
    FWords: array[0..3] of Int32;
    procedure Wipe();
    function Sum(): Int64;
  end;
procedure THold.Wipe();
begin
  FillByte(Self.FBlock, SizeOf(Self.FBlock), 3);
  FillByte(FWords, SizeOf(FWords), 1);
end;
function THold.Sum(): Int64;
var
  I: Int32;
  P: PByte;
begin
  Result := 0;
  P := PByte(@FBlock);
  Result := Result + P^;
  for I := 1 to 7 do
    Result := Result + FBlock[I];
  for I := 0 to 3 do
    Result := Result + FWords[I];
end;
function Local(): Int64;
var
  A: TBuf;
  P: PByte;
  I: Int32;
begin
  FillByte(A, SizeOf(A), 9);
  P := PByte(@A);
  P^ := 1;
  Result := 0;
  for I := 0 to 7 do
    Result := Result + A[I];
end;
var
  H: THold;
begin
  H := THold.Create();
  H.Wipe();
  WriteLn(H.Sum());
  WriteLn(Local());
  H.Free();
end.
