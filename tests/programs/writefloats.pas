program writefloats;
uses SysUtils;
type
  TBase = class
  end;
  TKid = class(TBase)
  end;
var
  D: Float64;
  F: Float32;
  O: TBase;
function Half(X: Float64): Float64;
begin
  Result := X / 2.0;
end;
procedure Show(X: Float64; Y: Float32; B: TBase);
begin
  WriteLn(X, ' ', Y, ' ', B.ClassName);
  WriteLn(Half(X) + 1.5);
  Write(X * 3.0);
  WriteLn();
end;
begin
  D := 3.25;
  F := 1.5;
  O := TKid.Create();
  Show(D, F, O);
  WriteLn(D, ' ', F, ' ', O.ClassName, ' ', Half(D));
  WriteLn(-D, ' ', D * 1000000.0, ' ', D / 3.0);
  try
    raise Exception.Create('x');
  except
    on E: Exception do
      WriteLn(E.ClassName, ' ', E.Message);
  end;
end.
