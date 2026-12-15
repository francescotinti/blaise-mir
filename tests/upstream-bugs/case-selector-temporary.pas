program CaseBug;
type
  TT = class
  public
    FN: Int;
    function N: Int;
  end;
function TT.N: Int;
begin
  Result := FN;
end;
function Mk(N: Int): TT;
begin
  Result := TT.Create();
  Result.FN := N;
end;
begin
  case Mk(15).N() of
    15: WriteLn('fifteen');
  else
    WriteLn('else');
  end;
end.
