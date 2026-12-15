program Strs;

{ String literals, Length, equality of strings, casts between classes and
  the is test. }

type
  TBase = class
  public
    FName: string;
    function Kind: string; virtual;
    function Named(const AName: string): Boolean;
    procedure Rename;
  end;

  TLeaf = class(TBase)
  public
    FWeight: Int;
    function Kind: string; override;
  end;

  TTwig = class(TLeaf)
  end;

function TBase.Kind: string;
begin
  Result := 'base';
end;

function TBase.Named(const AName: string): Boolean;
begin
  Result := FName = AName;
end;

procedure TBase.Rename;
begin
  if FName = '' then
    FName := 'none'
  else if FName <> 'none' then
    FName := 'was "set"\' + #9'tab';
end;

function TLeaf.Kind: string;
begin
  Result := 'leaf';
end;

function Greeting(N: Int): string;
begin
  if N = 0 then
    Result := ''
  else if N = 1 then
    Result := 'hello'
  else
    Result := 'hello, world: àè' + #10 + 'second line';
end;

function Len(const S: string): Int;
begin
  Result := Length(S) + Length('four');
end;

function LenOfField(B: TBase): Int;
begin
  Result := Length(B.FName);
end;

function IsHello(const S: string): Boolean;
begin
  Result := S = 'hello';
end;

function Differ(const A, B: string): Boolean;
begin
  Result := A <> B;
end;

function Classify(B: TBase): Int;
begin
  if B is TTwig then
    Result := 3
  else if B is TLeaf then
    Result := 2
  else if B is TBase then
    Result := 1
  else
    Result := 0;
end;

function WeightOf(B: TBase): Int;
begin
  if B is TLeaf then
    Result := TLeaf(B).FWeight
  else
    Result := -1;
end;

function AsBase(O: TObject): TBase;
begin
  Result := TBase(O);
end;

function SameObject(A: TBase; B: TObject): Boolean;
begin
  Result := Pointer(A) = Pointer(B);
end;

function FirstIs(const S: string; Code: Int): Boolean;
begin
  Result := (Length(S) > 0) and (Code = Ord('x'));
end;

function Pick(B: TBase): string;
begin
  if B.Named('pick') then
    Result := B.Kind()
  else
    Result := 'other';
end;

var
  B: TBase;
  L: TLeaf;
  T: TTwig;

begin
  B := TBase.Create();
  L := TLeaf.Create();
  T := TTwig.Create();
  L.FWeight := 42;
  WriteLn('[', Greeting(0), '] [', Greeting(1), '] [', Greeting(2), ']');
  WriteLn(Len(''), ' ', Len('abc'), ' ', LenOfField(B));
  WriteLn(IsHello('hello'), ' ', IsHello('hellO'), ' ', IsHello(''), ' ', IsHello(Greeting(1)));
  WriteLn(Differ('a', 'a'), ' ', Differ('a', 'b'), ' ', Differ('', 'b'));
  WriteLn(Classify(B), Classify(L), Classify(T), Classify(nil));
  WriteLn(WeightOf(B), ' ', WeightOf(L), ' ', WeightOf(T));
  WriteLn(AsBase(L).Kind(), ' ', AsBase(B).Kind(), ' ', SameObject(L, L), ' ', SameObject(L, B));
  WriteLn(FirstIs('q', 120), ' ', FirstIs('', 120), ' ', FirstIs('q', 1));
  B.Rename();
  WriteLn(B.FName, ' ', B.Named('none'), ' ', Pick(B));
  B.Rename();
  WriteLn(B.FName);
  B.FName := 'x';
  B.Rename();
  WriteLn(B.FName, ' ', Length(B.FName));
  L.FName := 'pick';
  WriteLn(Pick(L));
end.
