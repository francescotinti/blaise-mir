program closlist;
{ A list of closures: the generic list stores, reads and clears its
  elements through pointers.  (IndexOf never finds one in upstream's
  build, which compares where the closures are kept: the same here.  The
  list's ForEach, Any, All and Where are left out: upstream's build passes
  them the wrong word of the closure and crashes or reads at random.) }
uses SysUtils, Generics.Collections, Functional;
type
  TProc = reference to procedure();
  TTag = class
    FName: string;
    constructor Create(const AName: string);
    destructor Destroy; override;
  end;
constructor TTag.Create(const AName: string);
begin
  FName := AName;
end;
destructor TTag.Destroy;
begin
  WriteLn('gone ', FName);
  inherited Destroy();
end;
function Maker(const AName: string): TProc;
var
  T: TTag;
begin
  T := TTag.Create(AName);
  Result := procedure()
    begin
      WriteLn('run ', T.FName);
    end;
end;
procedure Run;
var
  L, W: TList<TProc>;
  P: TProc;
  I, N: Int;
begin
  L := TList<TProc>.Create();
  L.Add(Maker('a'));
  P := Maker('b');
  L.Add(P);
  P := nil;
  L.Add(Maker('c'));
  L.Insert(1, Maker('d'));
  WriteLn(L.Count);
  for I := 0 to L.Count - 1 do
  begin
    P := L[I];
    P();
  end;
  P := nil;
  L[2] := Maker('e');
  L.Delete(0);
  for P in L do
    P();
  P := nil;
  N := 0;
  P := L[0];
  WriteLn(L.IndexOf(P));
  P := nil;
  L.Clear();
  WriteLn(L.Count);
  L.Add(Maker('f'));
  L.Free();
end;
begin
  Run();
end.
