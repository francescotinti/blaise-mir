program builtins2;
{ Built-in routines that are one call into the runtime: raw memory, string
  ordering, files and paths. }

uses
  SysUtils;

type
  TBuf = class
  private
    FData: PChar;
    FSize: Int64;
  public
    constructor Create(ASize: Int64);
    destructor Destroy; override;
    procedure Grow(ASize: Int64);
    procedure Fill(AValue: Byte);
    function Sum(): Int64;
  end;

constructor TBuf.Create(ASize: Int64);
begin
  FSize := ASize;
  FData := GetMem(ASize);
  ZeroMem(FData, ASize);
end;

destructor TBuf.Destroy;
begin
  FreeMem(FData);
end;

procedure TBuf.Grow(ASize: Int64);
begin
  FData := ReallocMem(FData, ASize);
  FSize := ASize;
end;

procedure TBuf.Fill(AValue: Byte);
var
  I: Int64;
  P: PChar;
begin
  P := FData;
  for I := 0 to FSize - 1 do
    P[I] := AValue;
end;

function TBuf.Sum(): Int64;
var
  I: Int64;
  P: PChar;
begin
  Result := 0;
  P := FData;
  for I := 0 to FSize - 1 do
    Result := Result + P[I];
end;

function Order(const A, B: string): string;
var
  C: Int32;
begin
  C := CompareStr(A, B);
  if C < 0 then
    Result := A + ' < ' + B
  else if C > 0 then
    Result := A + ' > ' + B
  else
    Result := A + ' = ' + B;
  if CompareText(A, B) = 0 then
    Result := Result + ' (same text)';
end;

function OrderOfParts(const A, B: string): Int32;
begin
  Result := CompareStr(A + '!', B + '!');
end;

function Distance(A, B: Int64): Int64;
begin
  Result := Abs(A - B);
end;

function Distance32(A, B: Int32): Int64;
begin
  Result := Abs(A - B);
end;

function Capital(const S: string): string;
begin
  Result := UpCase(S) + Copy(S, 1, Length(S) - 1);
end;

function Files(const ADir: string): string;
var
  Path, Other: string;
begin
  Path := ADir + '/blaise-mir-builtins2.tmp';
  WriteFile(Path, 'one');
  AppendFile(Path, ' two');
  Result := ReadFile(Path);
  if FileAge(Path) > 0 then
    Result := Result + ' aged';
  Other := ChangeFileExt(Path, '.bak');
  Result := Result + ' ' + ExtractFileExt(Other);
  DeleteFile(Path);
  DeleteFile(ADir + '/' + 'blaise-mir-absent.tmp');
  if not FileExists(Path) then
    Result := Result + ' gone';
end;

function Here(): Boolean;
begin
  Result := (Length(GetCurrentDir()) > 0) and (Length(ParamStr(0)) > 0);
end;

procedure Leave(ACode: Int32);
begin
  WriteLn('leaving');
  Halt(ACode);
end;

var
  B: TBuf;
begin
  B := TBuf.Create(8);
  B.Fill(3);
  WriteLn(B.Sum());
  B.Grow(100);
  B.Fill(2);
  WriteLn(B.Sum());
  B.Free();
  WriteLn(Order('apple', 'banana'));
  WriteLn(Order('pear', 'Pear'));
  WriteLn(Order('same', 'same'));
  WriteLn(OrderOfParts('b', 'a'), ' ', OrderOfParts('a', 'b'));
  WriteLn(Distance(3, 10), ' ', Distance(10, 3), ' ', Distance(-5, -5));
  WriteLn(Distance32(-2000000000, 2000000000), ' ', Distance32(7, 9));
  WriteLn(Capital('word'));
  WriteLn(Files('/tmp'));
  WriteLn(Here());
  Leave(0);
  WriteLn('not reached');
end.
