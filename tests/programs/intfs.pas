program intfs;

uses
  SysUtils;

type
  IShape = interface
    function Area(): Int64;
    procedure Grow(N: Int64);
    function Name(): string;
    function Tag(const T: string; Wide: Boolean): string;
    function Many(const A: string; B, C, D, E, F, G: Int64): Int64;
  end;

  TSquare = class(TObject, IShape)
    Side: Int64;
    function Area(): Int64;
    procedure Grow(N: Int64);
    function Name(): string;
    function Tag(const T: string; Wide: Boolean): string;
    function Many(const A: string; B, C, D, E, F, G: Int64): Int64;
  end;

{ more arguments than there are registers for }
function TSquare.Many(const A: string; B, C, D, E, F, G: Int64): Int64;
begin
  Result := Length(A) + B + C * 10 + D * 100 + E * 1000 + F * 10000 + G * 100000 + Side;
end;

function TSquare.Area(): Int64;
begin
  Result := Side * Side;
end;

procedure TSquare.Grow(N: Int64);
begin
  Side := Side + N;
end;

function TSquare.Name(): string;
begin
  Result := 'square ' + IntToStr(Side);
end;

function TSquare.Tag(const T: string; Wide: Boolean): string;
begin
  if Wide then
    Result := T + ' : ' + IntToStr(Side)
  else
    Result := T + IntToStr(Side);
end;

function AreaOf(S: IShape): Int64;
begin
  Result := S.Area();
end;

procedure GrowBy(S: IShape; N: Int64);
begin
  S.Grow(N);
end;

function Describe(const S: IShape): string;
begin
  Result := S.Name() + '=' + IntToStr(S.Area());
end;

function Make(N: Int64): IShape;
var
  Q: TSquare;
begin
  Q := TSquare.Create();
  Q.Side := N;
  Result := Q;
end;

function Twice(N: Int64): Int64;
var
  L: IShape;
begin
  L := Make(N);
  GrowBy(L, N);
  Result := AreaOf(L);
end;

{ a variable that holds an object when an exception passes through }
function Risky(N: Int64): Int64;
var
  L: IShape;
begin
  L := Make(N);
  if N > 3 then
    raise Exception.Create('too big ' + L.Name());
  Result := L.Area();
end;

function Guarded(N: Int64): string;
begin
  try
    Result := IntToStr(Risky(N));
  except
    on E: Exception do
      Result := E.Message;
  end;
end;

function None(): IShape;
begin
  Result := nil;
end;

function Nils(N: Int64): Int64;
var
  L: IShape;
begin
  Result := 0;
  L := None();
  if L = nil then
    Result := Result + 1;
  L := Make(N);
  if L <> nil then
    Result := Result + 10;
  L := Make(N + 1);
  Result := Result + L.Area();
  L.Many('x' + IntToStr(N), 1, 2, 3, 4, 5, 6);
  Result := Result + L.Many('abc', N, 2, 3, 4, 5, 6);
  L := nil;
  if L = nil then
    Result := Result + 100;
end;

function Local(N: Int64): string;
var
  L: IShape;
  Q: TSquare;
begin
  Q := TSquare.Create();
  Q.Side := N;
  L := Q;
  GrowBy(L, 1);
  Result := L.Name() + ' ' + IntToStr(AreaOf(L));
  { the first object goes when the variable takes another }
  L := TSquare.Create();
  L.Grow(N);
  L.Name();
  Result := Result + ' ' + L.Tag('t' + IntToStr(N), N > 2) + L.Tag('u', False);
end;

var
  S: IShape;
  I: Int64;
begin
  for I := 1 to 50 do
    Local(I);
  WriteLn(Local(2), '|', Local(7));
  WriteLn(Nils(3));
  WriteLn(Guarded(2), ' ', Guarded(9));
  S := Make(3);
  WriteLn(AreaOf(S));
  GrowBy(S, 2);
  WriteLn(Describe(S));
  WriteLn(Twice(5));
end.
