program leaks;
uses SysUtils, Generics.Collections;
type
  TNode = class
    Next: TNode;
    Name: string;
    constructor Create(const AName: string);
  end;
  TPlain = class
    V: Int64;
  end;
constructor TNode.Create(const AName: string);
begin
  Name := AName;
end;
procedure Cycle();
var
  A, B: TNode;
begin
  A := TNode.Create('a');
  B := TNode.Create('b');
  A.Next := B;
  B.Next := A;
end;
procedure Clean();
var
  P: TPlain;
  L: TList<Int64>;
begin
  P := TPlain.Create();
  P.V := 3;
  L := TList<Int64>.Create();
  L.Add(P.V);
  WriteLn(L.Count);
end;
var
  K: TPlain;
begin
  Cycle();
  Clean();
  K := TPlain.Create();
  K.V := 1;
  Cycle();
  WriteLn('done');
end.
