program nestedref;
uses SysUtils;
type
  TS = class
    FState: Int64;
    function Handle(const AIn: string; out AOut: string; var ACount: Int64): Boolean;
  end;
function TS.Handle(const AIn: string; out AOut: string; var ACount: Int64): Boolean;
var
  L: string;

  function Refuse(const AError: string): Boolean;
  begin
    AOut := 'e=' + AError + L;
    ACount := ACount + 1 + FState;
    Result := False;
  end;

begin
  AOut := '';
  L := '/' + AIn;
  if Length(AIn) > 3 then
    Exit(Refuse('long'));
  if AIn = 'x' then
    Exit(Refuse('x' + IntToStr(ACount)));
  AOut := 'ok ' + AIn;
  Result := True;
end;
function Plain(var A: Int64; N: Int64): Int64;
  procedure Bump(K: Int64);
  begin
    A := A + K + N;
  end;
begin
  Bump(1);
  Bump(2);
  Result := A;
end;
var
  S: TS;
  O: string;
  C, I: Int64;
begin
  S := TS.Create();
  S.FState := 10;
  C := 0;
  for I := 1 to 20 do
  begin
    WriteLn(S.Handle('abcd', O, C), ' ', O, ' ', C);
    WriteLn(S.Handle('x', O, C), ' ', O, ' ', C);
    WriteLn(S.Handle('ab', O, C), ' ', O, ' ', C);
  end;
  WriteLn(Plain(C, 5), ' ', C);
  S.Free();
end.
