program nestcap;
{ Nested routines that use records and interfaces of the routine they are
  written in: a local, a parameter by value, const and var, two levels
  down; read, written field by field and whole, called through. }
type
  TState = record
    Count: Int;
    Name: string;
    W: Float64;
  end;
  TPt = record
    X, Y: Int;
  end;
  IInk = interface
    procedure Put(const AText: string);
  end;
  TInk = class(TObject, IInk)
    FTotal: Int;
    procedure Put(const AText: string);
    destructor Destroy(); override;
  end;
procedure TInk.Put(const AText: string);
begin
  Inc(FTotal);
  WriteLn('ink ', FTotal, ': ', AText);
end;
destructor TInk.Destroy();
begin
  WriteLn('ink gone');
  inherited Destroy();
end;
procedure Run(AN: Int);
var
  S: TState;
  P: TPt;
  procedure Step(AK: Int);
    procedure Deep();
    begin
      S.Count := S.Count + 100;
      P.Y := P.Y + 1;
    end;
  begin
    S.Count := S.Count + AK;
    S.Name := S.Name + 'x';
    S.W := S.W + 0.5;
    P.X := P.X + AK;
    if AK > 1 then
      Step(AK - 1)
    else
      Deep();
  end;
begin
  S.Count := 0;
  S.Name := 'n';
  S.W := 1.0;
  P.X := 0;
  P.Y := 0;
  Step(AN);
  WriteLn(S.Count, ' ', S.Name, ' ', Trunc(S.W * 10), ' ', P.X, ' ', P.Y);
end;
function Shift(const AChange: TPt; const AState: TState; ALine: Int): Int;
  function Moved(AL: Int): Int;
  begin
    Result := AL + AChange.X * 10 + AChange.Y + AState.Count + Length(AState.Name);
  end;
begin
  Result := Moved(ALine) + Moved(1);
end;
procedure Paint(AInk: IInk; const AWhat: string);
var
  Other: IInk;
  procedure Rule(AK: Int);
  begin
    AInk.Put(AWhat + IntToStr(AK));
    if Other <> nil then
      Other.Put('other');
  end;
begin
  Rule(1);
  Other := AInk;
  Rule(2);
end;
function ByValue(AP: TPt): Int;
  procedure Bump();
  begin
    AP.X := AP.X + 5;
  end;
begin
  Bump();
  Bump();
  Result := AP.X + AP.Y;
end;
procedure Fill(var AOut: TState; const AFrom: TState; AInk: IInk);
var
  Keep: IInk;
  procedure Outer(AK: Int);
    procedure Inner();
    begin
      AOut := AFrom;
      AOut.Count := AOut.Count + AK;
      Keep := AInk;
      Keep.Put(AOut.Name);
    end;
  begin
    Inner();
    AOut.Name := AOut.Name + '!';
  end;
begin
  Outer(5);
  if Keep <> nil then
    WriteLn('kept');
end;
var
  Q: TPt;
  T, U: TState;
  K: IInk;
begin
  Run(3);
  Q.X := 2;
  Q.Y := 3;
  T.Count := 7;
  T.Name := 'abc';
  WriteLn(Shift(Q, T, 4));
  K := TInk.Create();
  Paint(K, 'line');
  WriteLn(ByValue(Q), ' ', Q.X);
  U.Name := 'old';
  Fill(U, T, K);
  WriteLn(U.Count, ' ', U.Name, ' ', T.Name);
  K := nil;
end.
