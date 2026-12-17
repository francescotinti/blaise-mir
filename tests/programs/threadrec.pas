program threadrec;
uses SysUtils;
type
  TGen = record
    FA, FB, FC: UInt64;
    static function Create(ASeed: UInt64): TGen;
    function Next(): UInt64;
  end;
  TNamed = record
    Name: string;
    N: Int64;
  end;
static function TGen.Create(ASeed: UInt64): TGen;
begin
  Result.FA := ASeed;
  Result.FB := ASeed * 3;
  Result.FC := 1;
end;
function TGen.Next(): UInt64;
begin
  FA := FA * 5 + FB;
  FC := FC + 1;
  Result := FA;
end;
threadvar
  GGen: TGen;
  GSeeded: Boolean;
  GNamed: TNamed;
procedure Ensure();
begin
  if not GSeeded then
  begin
    GGen := TGen.Create(7);
    GSeeded := True;
  end;
end;
function Draw(): UInt64;
begin
  Ensure();
  Result := GGen.Next() + GGen.FC;
end;
function MakeNamed(V: Int64): TNamed;
begin
  Result.Name := 'n' + IntToStr(V);
  Result.N := V;
end;
procedure SetNamed(V: Int64);
begin
  GNamed := MakeNamed(V);
  GNamed.N := GNamed.N + 1;
end;
begin
  WriteLn(Draw());
  WriteLn(Draw());
  SetNamed(4);
  SetNamed(5);
  WriteLn(GNamed.Name, ' ', GNamed.N);
end.
