program setconst;

{ A set of more than 64 members kept as a constant, of the routine or of
  the program, asked about with 'in'. }

type
  TKind = (k0, k1, k2, k3, k4, k5, k6, k7, k8, k9, k10, k11, k12, k13, k14, k15, k16, k17, k18, k19, k20, k21, k22, k23, k24, k25, k26, k27, k28, k29, k30, k31, k32, k33, k34, k35, k36, k37, k38, k39, k40, k41, k42, k43, k44, k45, k46, k47, k48, k49, k50, k51, k52, k53, k54, k55, k56, k57, k58, k59, k60, k61, k62, k63, k64, k65, k66, k67, k68, k69, k70, k71, k72, k73, k74, k75, k76, k77, k78, k79);
  TKinds = set of TKind;

  TTok = class
  public
    FKind: TKind;
    function Kind(): TKind;
  end;

const
  Wide = [k1, k40, k70, k79];

function TTok.Kind(): TKind;
begin
  Result := FKind;
end;

function Classify(ATok: TTok): Int64;
const
  Openers = [k0, k3, k65, k66, k78];
  Closers = [k2, k64, k77];
begin
  Result := 0;
  if (ATok = nil) or not ((ATok.Kind() in Openers) or (ATok.Kind() in Closers)) then
    Exit;
  if ATok.Kind() in Openers then
    Result := 1
  else
    Result := 2;
  if ATok.FKind in Wide then
    Result := Result + 10;
end;

procedure Run;
var
  T: TTok;
  I: Int64;
  Sum: Int64;
  K: TKind;
begin
  T := TTok.Create();
  Sum := 0;
  for I := 0 to 79 do
  begin
    T.FKind := TKind(I);
    Sum := Sum * 3 + Classify(T);
    Sum := Sum mod 1000003;
    if T.Kind() in Wide then
      Write(I, ' ');
  end;
  WriteLn();
  WriteLn(Sum, ' ', Classify(nil));
  K := k70;
  WriteLn(K in Wide, ' ', k5 in Wide);
  T.Free();
end;

begin
  Run();
end.
