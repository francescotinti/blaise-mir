program inhstr;

{ A function's string taken from the inherited method: returned through
  Exit, assigned to Result, to a local, and passed on. }

uses SysUtils;

type
  TBase = class
  public
    function Tip(N: Int64): string; virtual;
  end;

  TMid = class(TBase)
  public
    function Tip(N: Int64): string; override;
  end;

  TTop = class(TMid)
  public
    function Tip(N: Int64): string; override;
    function Both(N: Int64): string;
  end;

function TBase.Tip(N: Int64): string;
begin
  Result := 'base' + IntToStr(N);
end;

function TMid.Tip(N: Int64): string;
begin
  if N < 0 then
    Exit(inherited Tip(N));
  Result := 'mid' + IntToStr(N);
end;

function TTop.Tip(N: Int64): string;
var
  S: string;
begin
  if N > 100 then
    Exit(inherited Tip(-N));
  if N > 10 then
  begin
    Result := inherited Tip(N);
    Exit;
  end;
  S := inherited Tip(N);
  Result := S + '+' + inherited Tip(N + 1);
end;

function TTop.Both(N: Int64): string;
begin
  Result := Tip(N) + '|' + Tip(N + 200);
end;

var
  T: TBase;
begin
  T := TTop.Create();
  WriteLn(T.Tip(1));
  WriteLn(T.Tip(50));
  WriteLn(T.Tip(500));
  WriteLn(TTop(T).Both(3));
  T.Free();
end.
