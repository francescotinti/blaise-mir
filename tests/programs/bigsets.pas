program bigsets;
type
  TCC = set of Byte;
  TNode = class
    Cls: TCC;
    Neg: Boolean;
    constructor Create();
    function Has(B: Int64): Boolean;
  end;
function EmptyClass(): TCC;
begin
  Result := [];
end;
function Compl(const ASet: TCC): TCC;
var
  I: Int64;
begin
  Result := [];
  for I := 0 to 255 do
    if not (I in ASet) then
      Result := Result + [I];
end;
function Fold(const ACls: TCC): TCC;
var
  I: Int64;
begin
  Result := ACls;
  for I := 65 to 90 do
    if I in ACls then
      Result := Result + [I + 32];
end;
constructor TNode.Create();
begin
  Cls := [];
  Neg := False;
end;
function TNode.Has(B: Int64): Boolean;
begin
  Result := (B >= 0) and (B in Cls);
end;
function Count(const S: TCC): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to 255 do
    if I in S then
      Result := Result + 1;
end;
function Build(N: TNode): Int64;
var
  Acc, Tmp: TCC;
begin
  Acc := [];
  Acc := Acc + [65];
  Acc := Acc + [66, 200];
  Tmp := Fold(Acc);
  Acc := Acc + Tmp;
  N.Cls := Acc;
  Tmp := N.Cls;
  Result := Count(Tmp) + Count(Compl(Acc));
end;
var
  N: TNode;
begin
  N := TNode.Create();
  WriteLn(Build(N));
  WriteLn(N.Has(97), N.Has(98), N.Has(99), Count(EmptyClass()));
  N.Free();
end.
