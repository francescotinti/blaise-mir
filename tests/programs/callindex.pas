program callindex;

{ An array index that runs code: the index comes first and the array is
  reached after it; an index out of range raises. }

uses
  SysUtils, Generics.Collections;

type
  TK = class
    N: Int64;
    D: array of Int64;
    S: array[0..7] of Int64;
    Map: TList<Int64>;
    constructor Create(AN: Int64);
    destructor Destroy; override;
    function Kind(): Int64; virtual;
    function Grow(): Int64;
    function RdS(O: TK): Int64;
    function RdD(O: TK): Int64;
    function RdMap(I: Int64): Int64;
    function RdGrown(): Int64;
    function Spread(): Int64;
  end;

  { objects in a fixed array, freed one by one }
  THold = class
    Items: array[0..3] of TK;
    constructor Create();
    destructor Destroy; override;
  end;

var
  G: array[0..3] of TK;

constructor TK.Create(AN: Int64);
var
  I: Int64;
begin
  N := AN;
  SetLength(D, 4);
  Map := TList<Int64>.Create();
  for I := 0 to 7 do
  begin
    S[I] := I * 10 + AN;
    Map.Add(7 - I);
  end;
  for I := 0 to 3 do
    D[I] := I * 100 + AN;
end;

destructor TK.Destroy;
begin
  Map.Free();
  inherited Destroy();
end;

function TK.Kind(): Int64;
begin
  Result := N;
end;

{ replaces the array the caller is about to index }
function TK.Grow(): Int64;
begin
  SetLength(D, 0);
  SetLength(D, 9);
  D[8] := 4242;
  Result := 8;
end;

function TK.RdS(O: TK): Int64;
begin
  Result := S[O.Kind()] + 1;
end;

function TK.RdD(O: TK): Int64;
begin
  Result := D[O.Kind()] + 1;
end;

function TK.RdMap(I: Int64): Int64;
begin
  Result := S[Map[I]] + D[Map[I + 4]];
end;

function TK.RdGrown(): Int64;
begin
  Result := D[Grow()];
end;

{ an index that runs code on the side being written }
function TK.Spread(): Int64;
var
  A: array of Int64;
  I: Int64;
begin
  SetLength(A, 8);
  for I := 0 to 7 do
    A[Map.Get(I)] := I * 3;
  Result := A[0] + A[7] * 100 + A[Map[2]];
end;

constructor THold.Create();
var
  I: Int64;
begin
  for I := 0 to 2 do
    Items[I] := TK.Create(I);
end;

destructor THold.Destroy;
var
  I: Int64;
begin
  for I := 0 to 3 do
    Items[I].Free();
  inherited Destroy();
end;

procedure Reg(A: TK);
begin
  G[A.Kind()] := A;
end;

function Guarded(A, O: TK): string;
begin
  try
    Result := IntToStr(A.RdD(O));
  except
    on E: Exception do
      Result := 'range';
  end;
end;

var
  K, L, Big: TK;
  H: THold;
  I: Int64;
begin
  for I := 1 to 10 do
  begin
    H := THold.Create();
    H.Free();
  end;
  K := TK.Create(2);
  L := TK.Create(3);
  Big := TK.Create(6);
  Reg(K);
  Reg(L);
  Reg(K);
  WriteLn(K.RdS(L), ' ', K.RdD(K), ' ', L.RdD(L), ' ', K.RdMap(1), ' ', G[2].N, G[3].N);
  WriteLn(Guarded(K, Big), ' ', Guarded(K, L), ' ', K.RdGrown(), ' ', L.Spread());
  for I := 0 to 3 do
    G[I] := nil;
  K.Free();
  L.Free();
  Big.Free();
end.
