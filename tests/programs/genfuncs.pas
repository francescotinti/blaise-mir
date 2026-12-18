program genfuncs;

{ Generic routines that are no methods: one body for each type they are
  called with. }

type
  TPair<T> = record
    A, B: T;
  end;
  TPoint = record
    X, Y: Int;
  end;
  TNamed = class
  public
    Name: string;
    constructor Create(const AName: string);
    destructor Destroy; override;
  end;

constructor TNamed.Create(const AName: string);
begin
  Name := AName;
end;

destructor TNamed.Destroy;
begin
  WriteLn('gone ', Name);
  inherited Destroy();
end;

function Pick<T>(const V: T): T;
begin
  Result := V;
end;

function Second<T>(const P: TPair<T>): T;
begin
  Result := P.B;
end;

procedure Swap<T>(var A, B: T);
var
  Tmp: T;
begin
  Tmp := A;
  A := B;
  B := Tmp;
end;

function Twice<T>(const V: T): TPair<T>;
begin
  Result.A := V;
  Result.B := V;
end;

procedure Run();
var
  P: TPoint;
  Q: TPair<TPoint>;
  S, T: string;
  I, J: Int;
  N, M: TNamed;
  PS: TPair<string>;
begin
  P.X := 3;
  P.Y := 4;
  Q.A := Pick<TPoint>(P);
  Q.B := Pick(Q.A);
  Q.B.Y := 9;
  WriteLn(Q.A.X, ' ', Q.A.Y, ' ', Second<TPoint>(Q).Y);
  WriteLn(Pick<Int>(5), ' ', Pick<string>('text' + IntToStr(1)));
  S := 'left' + IntToStr(1);
  T := 'right' + IntToStr(2);
  Swap<string>(S, T);
  I := 1;
  J := 2;
  Swap<Int>(I, J);
  WriteLn(S, ' ', T, ' ', I, ' ', J);
  PS := Twice<string>(S + '!');
  WriteLn(PS.A, ' ', Second<string>(PS));
  N := TNamed.Create('n');
  M := TNamed.Create('m');
  Swap<TNamed>(N, M);
  WriteLn(N.Name, ' ', M.Name, ' ', Pick<TNamed>(N).Name);
  N := nil;
  WriteLn('end');
end;

begin
  Run();
end.
