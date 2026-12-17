program unitcycle;
uses
  cyc.shapes, cyc.report;
var
  A, B: TShape;
begin
  A := TShape.Create('triangle', 3);
  WriteLn(A.Describe());
  B := TShape.Create('square', 4);
  WriteLn(B.Describe());
  WriteLn(Line(A));
  WriteLn(Total());
end.
