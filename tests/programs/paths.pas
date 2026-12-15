program Paths;

{ The runtime's path and file routines and SizeOf through the IR: a string
  the runtime makes is owned at once, an argument made on the way is released
  after the call. }

type
  TRec = record
    A: Int32;
    B: Int64;
    C: UInt8;
  end;

function Join(const ADir, AName: string): string;
begin
  Result := IncludeTrailingPathDelimiter(ADir) + AName;
end;

function Parts(const APath: string): string;
begin
  Result := ExtractFilePath(APath) + '|' + ExtractFileName(APath) + '|' +
    ExtractFileDir(APath) + '|' + ExtractFileExt(APath) + '|' +
    ExcludeTrailingPathDelimiter(ExtractFilePath(APath));
end;

function Exists(const ADir, AName: string): Int;
begin
  Result := 0;
  if FileExists(Join(ADir, AName)) then
    Result := Result + 1;
  if DirectoryExists(ADir) then
    Result := Result + 2;
  if FileExists(ADir + AName) or DirectoryExists(ExtractFileDir(Join(ADir, AName))) then
    Result := Result + 4;
  if not FileExists(AName + '.nothing') then
    Result := Result + 8;
end;

function Env(const AName: string): Int;
var
  S: string;
begin
  S := GetEnvironmentVariable(AName);
  Result := Length(GetEnvironmentVariable(AName + '_NOT_SET_ANYWHERE')) * 100;
  if Length(S) > 0 then
    Result := Result + 1;
end;

function Sizes(N: Int; const R: TRec): Int;
var
  B: UInt8;
  W: Int16;
begin
  Result := SizeOf(N) * 1000000 + SizeOf(TRec) * 10000 + SizeOf(R) * 100 +
    SizeOf(B) * 10 + SizeOf(W) + SizeOf(Pointer) + SizeOf(Boolean);
end;

function Loop(N: Int): Int;
var
  I: Int;
  S: string;
begin
  Result := 0;
  S := '/a';
  for I := 1 to N do
  begin
    S := Join(S, 'b') + ExtractFileExt('x.e' + ExtractFileName(S));
    Result := Result + Length(ExtractFileName(S)) + Exists(S, 'q');
  end;
end;

var
  R: TRec;
begin
  WriteLn(Join('/tmp', 'x.pas'), ' ', Join('/tmp/', 'y'), ' ', Join('', 'z'));
  WriteLn(Parts('/usr/lib/thing.tar.gz'));
  WriteLn(Parts('plain'));
  WriteLn(Parts('/'));
  WriteLn(Exists('/', 'tmp'), ' ', Exists('/tmp', ''), ' ', Exists('/nowhere/at/all', 'f'));
  WriteLn(Env('PATH'));
  WriteLn(Sizes(1, R));
  WriteLn(Loop(40));
end.
