program Shapes;
uses
  SysUtils, Classes, Generics.Collections;
type
  TShape = class
  public
    function Area: Float64; virtual; abstract;
  end;
  TSquare = class(TShape)
  public
    Side: Float64;
    function Area: Float64; override;
  end;
function TSquare.Area: Float64;
begin
  Result := Side * Side;
end;
var
  L: TList<string>;
  S: TStringList;
  Sq: TSquare;
  I: Int;
begin
  L := TList<string>.Create();
  L.Add('uno');
  L.Add('due');
  S := TStringList.Create();
  for I := 0 to L.Count - 1 do
    S.Add(UpperCase(L[I]));
  WriteLn(S.Text);
  Sq := TSquare.Create();
  Sq.Side := 3;
  WriteLn(Format('%d items, area %s', [S.Count, FloatToStr(Sq.Area())]));
  try
    WriteLn(L[5]);
  except
    on E: Exception do
      WriteLn('caught: ', E.ClassName);
  end;
end.
