program raisetmp;
uses SysUtils, Generics.Collections;
type
  EGen = class(Exception);
  TParam = class
    TypeName: string;
    Name: string;
    destructor Destroy; override;
  end;
  TMember = class
    Params: TList<TParam>;
    Name: string;
    constructor Create();
    function First(): TParam;
  end;
destructor TParam.Destroy;
begin
  WriteLn('param gone ', Name);
  inherited Destroy();
end;
constructor TMember.Create();
begin
  Params := TList<TParam>.Create();
end;
function TMember.First(): TParam;
begin
  Result := Params[0];
end;
function Make(const N: string): TMember;
var
  P: TParam;
begin
  Result := TMember.Create();
  Result.Name := N;
  P := TParam.Create();
  P.TypeName := 'T' + N;
  P.Name := 'p' + N;
  Result.Params.Add(P);
end;
procedure Check(M: TMember; I: Int);
begin
  if I = 0 then
    raise EGen.Create('type ' + M.Params[I].TypeName + ' of ' + M.Params[I].Name + ' is not allowed');
  WriteLn('fine ', M.Name);
end;
procedure CheckFirst(M: TMember);
begin
  raise EGen.Create(M.First().Name);
end;
procedure CheckMade(const N: string);
begin
  raise EGen.Create(Make(N).Name + '!');
end;
var
  M: TMember;
  I: Int;
begin
  M := Make('a');
  for I := 0 to 2 do
  begin
    try
      case I of
        0: Check(M, 0);
        1: CheckFirst(M);
        2: CheckMade('z');
      end;
    except
      on E: EGen do
        WriteLn('caught ', E.Message);
    end;
  end;
  Check(M, 1);
  WriteLn('end');
end.
