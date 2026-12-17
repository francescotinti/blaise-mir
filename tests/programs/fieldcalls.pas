program fieldcalls;
uses SysUtils;
type
  TProcPtr = procedure(AArg: Pointer);
  TFnPtr = function(A: Int64): Int64;
  TTask = class
    Proc: TProcPtr;
    Fn: TFnPtr;
    Arg: Pointer;
    Key: string;
    constructor Create(N: Int64);
    procedure Grow(N: Int64);
    function RunSelf(): Int64;
  end;
  IReader = interface
    function ReadLine(var ALine: string): Boolean;
    procedure Split(const S: string; out A: Int64; out B: string);
    function Next(var N: Int64): Int64;
  end;
  TReader = class(IReader)
    FCount: Int64;
    function ReadLine(var ALine: string): Boolean;
    procedure Split(const S: string; out A: Int64; out B: string);
    function Next(var N: Int64): Int64;
  end;
var
  GHits: Int64;
procedure Hit(AArg: Pointer);
begin
  GHits := GHits + 1;
  if AArg = nil then
    GHits := GHits + 10;
end;
function Twice(A: Int64): Int64;
begin
  Result := A * 2;
end;
constructor TTask.Create(N: Int64);
begin
  SetLength(Key, N);
  Proc := @Hit;
  Fn := @Twice;
end;
procedure TTask.Grow(N: Int64);
begin
  SetLength(Key, Length(Key) + N);
end;
function TTask.RunSelf(): Int64;
begin
  Proc(Arg);
  Result := Fn(4);
end;
function RunTask(T: TTask): Int64;
begin
  T.Proc(T.Arg);
  Result := T.Fn(21);
  SetLength(T.Key, 3);
end;
function TReader.ReadLine(var ALine: string): Boolean;
begin
  FCount := FCount + 1;
  ALine := ALine + 'line ' + IntToStr(FCount);
  Result := FCount < 3;
end;
procedure TReader.Split(const S: string; out A: Int64; out B: string);
begin
  A := Length(S);
  B := S + '!';
end;
function TReader.Next(var N: Int64): Int64;
begin
  N := N + 1;
  Result := N * 10;
end;
type
  THolder = class
    FLine: string;
    FNum: Int64;
    procedure Use(R: IReader);
  end;
procedure THolder.Use(R: IReader);
begin
  while R.ReadLine(FLine) do
    WriteLn(FLine);
  WriteLn(R.Next(FNum), ' ', FNum);
  R.Split(FLine, FNum, FLine);
  WriteLn(FLine, ' ', FNum);
end;
procedure UseReader(R: IReader);
var
  L, B: string;
  N: Int64;
begin
  L := '';
  while R.ReadLine(L) do
    WriteLn(L);
  WriteLn(L);
  N := 4;
  WriteLn(R.Next(N), ' ', N);
  R.Split(L, N, B);
  WriteLn(N, ' ', B);
end;
var
  T: TTask;
  R: IReader;
  H: THolder;
begin
  T := TTask.Create(5);
  T.Grow(2);
  WriteLn(Length(T.Key));
  WriteLn(RunTask(T), ' ', T.RunSelf(), ' ', GHits, ' ', Length(T.Key));
  T.Free();
  R := TReader.Create();
  UseReader(R);
  R := TReader.Create();
  H := THolder.Create();
  H.Use(R);
  H.Free();
end.
