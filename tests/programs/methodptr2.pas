program methodptr2;

{ A 'function of object' kept in a field and in a local: cleared, wired to
  a method, tested with Assigned, called; and an element of an array passed
  by reference. }

uses
  SysUtils;

type
  TFn = function(const S: string): string of object;
  TRun = procedure of object;
  PPtr = ^Pointer;

  TKit = class
    Tag: string;
    Runs: Int64;
    function Name(const S: string): string;
    function Loud(const S: string): string; virtual;
    procedure Run(); virtual;
  end;

  TKit2 = class(TKit)
    function Loud(const S: string): string; override;
  end;

  TLk = class
    F: TFn;
    N: Int64;
    constructor Create();
    function Use(const S: string): string;
    procedure Close(var H: Int64);
    function Handles(): Int64;
  end;

function TKit.Name(const S: string): string;
begin
  Result := Tag + ':' + S;
end;

function TKit.Loud(const S: string): string;
begin
  Result := UpperCase(S);
end;

procedure TKit.Run();
begin
  Runs := Runs + 1;
end;

function TKit2.Loud(const S: string): string;
begin
  Result := UpperCase(S) + '!!';
end;

constructor TLk.Create();
begin
  F := nil;
  N := 0;
end;

function TLk.Use(const S: string): string;
begin
  if Assigned(F) then
    Result := F(S) + '/' + F(S + S)
  else
    Result := S;
end;

procedure TLk.Close(var H: Int64);
begin
  N := N + H;
  H := -1;
end;

function TLk.Handles(): Int64;
var
  Hs: array[0..3] of Int64;
  D: array of Int64;
  I: Int64;
begin
  SetLength(D, 3);
  for I := 0 to 3 do
    Hs[I] := I + 1;
  for I := 0 to 2 do
    D[I] := (I + 1) * 10;
  Close(Hs[1]);
  for I := 0 to 2 do
    Close(D[I]);
  Close(Hs[3]);
  Result := N * 1000 + Hs[0] + Hs[1] + Hs[2] + Hs[3] + D[0] + D[2];
end;

procedure Wire(L: TLk; K: TKit; Loud: Boolean);
begin
  if Loud then
    L.F := @K.Loud
  else
    L.F := @K.Name;
end;

procedure Unwire(L: TLk);
begin
  L.F := nil;
end;

function SameCode(K: TKit): Boolean;
var
  E, G: TRun;
begin
  E := @K.Run;
  G := E;
  Result := Assigned(E) and (PPtr(@E)^ = PPtr(@G)^);
  G := nil;
  Result := Result and not Assigned(G);
end;

var
  L: TLk;
  K: TKit;
  K2: TKit2;
  I: Int64;
begin
  L := TLk.Create();
  K := TKit.Create();
  K.Tag := 'kit';
  K2 := TKit2.Create();
  K2.Tag := 'two';
  WriteLn(L.Use('plain'));
  for I := 1 to 20 do
  begin
    Wire(L, K, (I mod 2) = 0);
    L.Use('x' + IntToStr(I));
  end;
  Wire(L, K, False);
  WriteLn(L.Use('a'));
  Wire(L, K2, True);
  WriteLn(L.Use('b'));
  Wire(L, K2, False);
  WriteLn(L.Use('c'));
  Unwire(L);
  WriteLn(L.Use('d'), ' ', SameCode(K), ' ', L.Handles());
  L.Free();
  K.Free();
  K2.Free();
end.
