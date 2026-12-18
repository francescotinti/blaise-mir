program indexpr;

{ Calls through an address an expression gives: a pointer kept as a plain
  Pointer, cast to a routine type where it is called.  As a value, as a
  statement, with a counted result taken or dropped. }

uses SysUtils;

type
  TAdd = function(A, B: Int32): Int32;
  TNote = procedure(const S: string; N: Int64);
  TName = function(N: Int64): string;
  TScale = function(X: Float64; K: Int32): Float64;

  TLib = class
  public
    FAdd: Pointer;
    FNote: Pointer;
    FName: Pointer;
    FScale: Pointer;
    FCalls: Int64;
    function Sum(A, B: Int32): Int32;
    function Positive(A: Int32): Boolean;
    procedure Tell(const S: string);
    function Name(N: Int64): string;
    procedure Drop(N: Int64);
    function Next(): Int32;
  end;

function Add(A, B: Int32): Int32;
begin
  Result := A + B;
end;

procedure Note(const S: string; N: Int64);
begin
  WriteLn('note ', S, ' ', N);
end;

function NameOf(N: Int64): string;
begin
  Result := 'n' + IntToStr(N);
end;

function Scale(X: Float64; K: Int32): Float64;
begin
  Result := X * K;
end;

function TLib.Next(): Int32;
begin
  FCalls := FCalls + 1;
  Result := Int32(FCalls);
end;

function TLib.Sum(A, B: Int32): Int32;
begin
  if FAdd = nil then
    Exit(-1);
  Result := TAdd(FAdd)(A, B);
end;

function TLib.Positive(A: Int32): Boolean;
begin
  Result := TAdd(FAdd)(A, Next()) <> 0;
end;

procedure TLib.Tell(const S: string);
begin
  if FNote <> nil then
    TNote(FNote)(S + '!', FCalls);
end;

function TLib.Name(N: Int64): string;
begin
  Result := TName(FName)(N) + '/' + TName(FName)(N + 1);
end;

procedure TLib.Drop(N: Int64);
begin
  TName(FName)(N);
  TAdd(FAdd)(1, 2);
end;

var
  L: TLib;
  P: Pointer;
  D: Float64;
begin
  L := TLib.Create();
  WriteLn(L.Sum(1, 2));
  L.FAdd := Pointer(@Add);
  L.FNote := Pointer(@Note);
  L.FName := Pointer(@NameOf);
  L.FScale := Pointer(@Scale);
  WriteLn(L.Sum(3, 4));
  WriteLn(L.Positive(-1));
  WriteLn(L.Positive(5));
  L.Tell('a');
  WriteLn(L.Name(7));
  L.Drop(9);
  P := L.FAdd;
  WriteLn(TAdd(P)(20, 22));
  D := TScale(L.FScale)(1.5, 3);
  WriteLn(D:0:2);
  TNote(L.FNote)('direct', 5);
  L.Free();
end.
