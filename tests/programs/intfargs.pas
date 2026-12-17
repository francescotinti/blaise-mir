program intfargs;
uses SysUtils;
type
  ILoader = interface
    function Load(const Name: string): string;
  end;
  TRes = record
    Text: string;
    Count: Int;
  end;
  TDisk = class(TObject, ILoader)
    Prefix: string;
    function Load(const Name: string): string;
    destructor Destroy; override;
  end;
  TUser = class
    FLoader: ILoader;
    constructor Create(ALoader: ILoader);
    function Use(const N: string): string;
  end;
function TDisk.Load(const Name: string): string;
begin
  Result := Prefix + Name;
end;
destructor TDisk.Destroy;
begin
  WriteLn('disk gone ', Prefix);
  inherited Destroy();
end;
constructor TUser.Create(ALoader: ILoader);
begin
  FLoader := ALoader;
end;
function TUser.Use(const N: string): string;
begin
  if FLoader = nil then
    Result := 'none'
  else
    Result := FLoader.Load(N);
end;
function Page(const Source, MainFile, Prelude: string; Loader: ILoader): TRes;
begin
  Result.Text := Prelude + Source;
  Result.Count := Length(MainFile);
  if Loader <> nil then
    Result.Text := Result.Text + Loader.Load(MainFile);
end;
function Plain(const Source: string): TRes;
begin
  Result := Page(Source, 'm', 'p:', nil);
end;
function Count3(A, B, C: Int; Loader: ILoader): Int;
begin
  Result := A + B + C;
  if Loader <> nil then
    Result := Result + Length(Loader.Load('xx'));
end;
var
  GDisk: TDisk;
procedure Run();
var
  D: TDisk;
  L: ILoader;
  U: TUser;
  R: TRes;
begin
  D := TDisk.Create();
  D.Prefix := 'd/';
  L := D;
  R := Page('src', 'main', 'pre:', L);
  WriteLn(R.Text, ' ', R.Count);
  R := Page('src', 'main', 'pre:', D);
  WriteLn(R.Text, ' ', R.Count);
  R := Plain('only');
  WriteLn(R.Text, ' ', R.Count);
  WriteLn(Count3(1, 2, 3, nil), ' ', Count3(1, 2, 3, D), ' ', Count3(1, 2, 3, L));
  U := TUser.Create(D);
  WriteLn(U.Use('a'));
  U := TUser.Create(nil);
  WriteLn(U.Use('b'));
  U := TUser.Create(GDisk);
  WriteLn(U.Use('c'));
  U := TUser.Create(L);
  WriteLn(U.Use('d'));
end;
function NewDisk(const P: string): TDisk;
begin
  Result := TDisk.Create();
  Result.Prefix := P;
end;
procedure Made();
var
  R: TRes;
  U: TUser;
begin
  R := Page('a', 'm1', 'p:', TDisk.Create());
  WriteLn(R.Text, ' ', R.Count);
  WriteLn('after first');
  R := Page('b', 'm2', 'p:', NewDisk('n/'));
  WriteLn(R.Text, ' ', R.Count);
  WriteLn(Page('c', 'm3', 'p:', NewDisk('o/')).Text);
  WriteLn(Count3(1, 1, 1, NewDisk('q/')));
  try
    Page('d', 'm4', 'p:', NewDisk('r/'));
  except
    WriteLn('never');
  end;
  WriteLn('before user');
  U := TUser.Create(NewDisk('u/'));
  WriteLn(U.Use('e'));
  U := nil;
  WriteLn('made end');
end;
begin
  GDisk := TDisk.Create();
  GDisk.Prefix := 'g/';
  Run();
  Made();
  WriteLn('end');
end.
