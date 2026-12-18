program argorder;
{ The order a call's arguments are evaluated in: upstream takes first the
  ones it has to keep or build aside, then the others; and the order what
  they made is given back in. }
type
  TPair = record
    A, B: Int;
  end;
  INamed = interface
    function Title(const APrefix: string; AN: Int): string;
    function Mark(AN: Int; const AText: string; O: TObject; AM: Int): Int;
  end;
  TObj = class(INamed)
    FName: string;
    constructor Create(const AName: string);
    constructor CreateTwo(AN: Int; const AName: string; AM: Int);
    destructor Destroy; override;
    function Title(const APrefix: string; AN: Int): string;
    procedure Show(AN: Int; const AText: string; AM: Int);
    function Mark(AN: Int; const AText: string; O: TObject; AM: Int): Int;
    function Twice(AN: Int): TPair;
  end;
  TFn = function(A: Int; const S: string; B: Int): Int;
var
  G: string;
constructor TObj.Create(const AName: string);
begin
  FName := AName;
end;
constructor TObj.CreateTwo(AN: Int; const AName: string; AM: Int);
begin
  FName := AName + IntToStr(AN + AM);
end;
destructor TObj.Destroy;
begin
  WriteLn('free ', FName);
  inherited Destroy();
end;
function TObj.Title(const APrefix: string; AN: Int): string;
begin
  Result := APrefix + FName + IntToStr(AN);
end;
procedure TObj.Show(AN: Int; const AText: string; AM: Int);
begin
  WriteLn('show ', FName, ' ', AN, ' ', AText, ' ', AM);
end;
function TObj.Mark(AN: Int; const AText: string; O: TObject; AM: Int): Int;
begin
  WriteLn('mark ', FName, ' ', AN, ' ', AText, ' ', O <> nil, ' ', AM);
  Result := AN + AM;
end;
function TObj.Twice(AN: Int): TPair;
begin
  WriteLn('twice ', FName);
  Result.A := AN;
  Result.B := AN * 2;
end;
function SayInt(const AWhat: string; AValue: Int): Int;
begin
  WriteLn('int ', AWhat);
  Result := AValue;
end;
function Name(const AWhat: string): string;
begin
  WriteLn('name ', AWhat);
  Result := AWhat + '.';
end;
function Make(const AWhat: string): TObj;
begin
  WriteLn('make ', AWhat);
  Result := TObj.Create(AWhat);
end;
function MakeNamed(const AWhat: string): INamed;
begin
  WriteLn('named ', AWhat);
  Result := TObj.Create(AWhat);
end;
function Pair(const AWhat: string; A, B: Int): TPair;
begin
  WriteLn('pair ', AWhat);
  Result.A := A;
  Result.B := B;
end;
function Ints(const AWhat: string; AN: Int): array of Int;
begin
  WriteLn('ints ', AWhat);
  SetLength(Result, AN);
end;
function Touch(const AWhat: string): Int;
begin
  WriteLn('touch ', AWhat);
  G := G + AWhat;
  Result := Length(G);
end;
procedure Two(A: Int; const S: string; B: Int);
begin
  WriteLn('two ', A, ' ', S, ' ', B);
end;
function TwoF(A: Int; const S: string; B: Int): Int;
begin
  WriteLn('twof ', A, ' ', S, ' ', B);
  Result := A + B;
end;
procedure ByValue(A: Int; S: string; B: Int);
begin
  WriteLn('byvalue ', A, ' ', S, ' ', B);
end;
procedure Three(A: Int; O: TObj; const S: string; B: Int);
begin
  WriteLn('three ', A, ' ', O.FName, ' ', S, ' ', B);
end;
procedure Lits(A: Int; const AItems: array of Int; B: Int);
begin
  WriteLn('lits ', A, ' ', Length(AItems), ' ', B);
end;
procedure Recs(A: Int; const P: TPair; B: Int; const Q: TPair);
begin
  WriteLn('recs ', A, ' ', P.A, P.B, ' ', B, ' ', Q.A, Q.B);
end;
procedure Named(A: Int; const N: INamed; B: Int);
begin
  WriteLn('named ', A, ' ', N.Title('t', 1), ' ', B);
end;
procedure Arr(A: Int; const AItems: array of Int; B: Int; D: array of Int);
begin
  WriteLn('arr ', A, ' ', Length(AItems), ' ', B, ' ', Length(D));
end;
procedure Objs(A, B2: TObj; const S: string; C: TObj);
begin
  WriteLn('objs ', A.FName, ' ', B2.FName, ' ', S, ' ', C.FName);
end;
procedure Run;
var
  O: TObj;
  N: INamed;
  F: TFn;
  L: string;
  P: TPair;
begin
  Two(SayInt('a', 1), Name('n'), SayInt('b', 2));
  ByValue(SayInt('a', 1), Name('n'), SayInt('b', 2));
  Three(SayInt('a', 1), Make('o'), Name('n'), SayInt('b', 2));
  Lits(SayInt('a', 1), [SayInt('x', 5), SayInt('y', 6)], SayInt('b', 2));
  Recs(SayInt('a', 1), Pair('p', 1, 2), SayInt('b', 2), Pair('q', 3, 4));
  Named(SayInt('a', 1), MakeNamed('i'), SayInt('b', 2));
  Arr(SayInt('a', 1), Ints('open', 2), SayInt('b', 2), Ints('dyn', 3));
  Objs(Make('o1'), Make('o2'), Name('s'), Make('o3'));
  { a string something else can change is read first }
  G := 'g';
  Two(Touch('x'), G, Touch('y'));
  L := 'l';
  Two(SayInt('a', 1), L + '!', SayInt('b', 2));
  Two(SayInt('a', 1), L, SayInt('b', 2));
  { a method: the receiver and the arguments }
  O := TObj.Create('obj');
  O.Show(SayInt('a', 1), Name('n'), SayInt('b', 2));
  Make('tmp').Show(SayInt('a', 1), Name('n'), SayInt('b', 2));
  WriteLn(O.Title(Name('pre'), SayInt('n', 3)));
  P := O.Twice(SayInt('t', 4));
  WriteLn(P.A, P.B);
  Recs(SayInt('a', 1), O.Twice(SayInt('t', 5)), SayInt('b', 2), P);
  { a constructor }
  O.Free();
  O := TObj.CreateTwo(SayInt('a', 1), Name('ctor'), SayInt('b', 2));
  WriteLn(O.FName);
  { through a routine's address }
  F := @TwoF;
  WriteLn(F(SayInt('a', 1), Name('n'), SayInt('b', 2)));
  { through an interface }
  N := O;
  WriteLn(N.Title(Name('pre'), SayInt('n', 7)));
  WriteLn(MakeNamed('j').Title(Name('pre'), SayInt('n', 8)));
  WriteLn(N.Mark(SayInt('a', 1), Name('n'), Make('arg'), SayInt('b', 2)));
  WriteLn(N.Mark(SayInt('a', 1), L, O, SayInt('b', 2)));
  WriteLn(MakeNamed('k').Mark(SayInt('a', 1), Name('n'), Make('arg2'), SayInt('b', 2)));
  { calls inside calls }
  Two(TwoF(SayInt('a', 1), Name('in'), SayInt('b', 2)), Name('out'), SayInt('c', 3));
  N := nil;
end;
begin
  Run();
end.
