unit cyc.shapes;
{ Its implementation uses cyc.report, whose interface uses this unit:
  no order lets both be analysed whole. }
interface
type
  TShape = class
    Name: string;
    Sides: Int;
    constructor Create(const AName: string; ASides: Int);
    function Describe(): string;
  end;
function ShapeCount(): Int;
implementation
uses
  SysUtils, cyc.report;
var
  Made: Int = 0;
constructor TShape.Create(const AName: string; ASides: Int);
begin
  Name := AName;
  Sides := ASides;
  Made := Made + 1;
end;
function TShape.Describe(): string;
begin
  Result := Line(Self) + ' #' + IntToStr(Made);
end;
function ShapeCount(): Int;
begin
  Result := Made;
end;
end.
