unit cyc.report;
interface
uses
  cyc.shapes;
function Line(S: TShape): string;
function Total(): string;
implementation
uses
  SysUtils;
function Line(S: TShape): string;
begin
  Result := S.Name + ' has ' + IntToStr(S.Sides) + ' sides';
end;
function Total(): string;
begin
  Result := IntToStr(ShapeCount()) + ' shapes';
end;
end.
