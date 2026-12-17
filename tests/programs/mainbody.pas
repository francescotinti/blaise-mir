program mainbody;
uses SysUtils;
type
  TG = class
    N: Int64;
    destructor Destroy(); override;
  end;
  TFn = reference to function(X: Int64): Int64;
var
  GName: string;
  GObj: TG;
  I: Int64;
  Fn: TFn;
destructor TG.Destroy();
begin
  WriteLn('destroy ', N);
end;
begin
  GObj := TG.Create();
  GObj.N := 7;
  for I := 0 to 2 do
  begin
    GName := GName + 'it' + IntToStr(I);
  end;
  try
    raise Exception.Create('boom');
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  Fn := function(X: Int64): Int64
    begin
      Result := X + 5;
    end;
  WriteLn(Fn(3), ' ', GName);
  if GName = 'it0it1it2' then
    Exit;
  WriteLn('not here');
end.
