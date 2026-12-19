program emptyrecref;
{ A record without fields passed by var, out, const and value: to a method,
  to a routine, and eight times by reference to one routine.  The slot of a
  parameter by reference holds the argument's address, whatever the size of
  the argument's type; upstream before ea91d220 gave it no room on x86-64
  and wrote the address over the saved frame pointer, so this program
  printed its lines and then crashed.  Reduced from upstream's test
  TestRun_Record_WithoutFields_ByReference. }
type
  TE = record
    function N(K: Int32): Int32;
  end;
  TC = class
    function M(var A: TE; out B: TE; const C: TE; D: TE; K: Int32): TE;
  end;
function TE.N(K: Int32): Int32;
begin
  Result := K;
end;
function TC.M(var A: TE; out B: TE; const C: TE; D: TE; K: Int32): TE;
begin
  B := A;
  Result := C;
  WriteLn(K, ' ', A.N(1), B.N(2), C.N(3), D.N(4));
end;
function F(var A: TE; B: TE; K: Int32): Int32;
begin
  Result := K + A.N(1);
end;
function Many(var A, B, C, D, E, F, G, H: TE; K: Int32): Int32;
begin
  Result := K;
end;
procedure Run();
var
  C: TC;
  G, E: TE;
  X: Int32;
begin
  X := 42;
  C := TC.Create();
  E := C.M(G, E, G, E, 12);
  WriteLn(F(G, E, 14));
  WriteLn(Many(G, G, G, G, G, G, G, G, 15));
  WriteLn(X);
end;
begin
  Run();
  WriteLn('end');
end.
