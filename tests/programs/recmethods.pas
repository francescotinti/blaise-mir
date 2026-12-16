program recmethods;
uses SysUtils;
type
  TCnt = record
    FA, FB: Int64;
    FTag: Int32;
    static function Make(AA: Int64): TCnt;
    static function Sum3(A, B, C: Int64): Int64;
    function Total(): Int64;
    procedure Bump(N: Int64);
    function Scaled(K: Int64): TCnt;
  end;
  THold = class
    FC: TCnt;
    function Go(N: Int64): Int64;
  end;
static function TCnt.Make(AA: Int64): TCnt;
begin
  Result.FA := AA;
  Result.FB := AA * 2;
  Result.FTag := 7;
end;
static function TCnt.Sum3(A, B, C: Int64): Int64;
begin
  Result := A + B + C;
end;
function TCnt.Total(): Int64;
begin
  Result := FA + FB + FTag;
end;
procedure TCnt.Bump(N: Int64);
begin
  FA := FA + N;
  Self.FB := Self.FB - 1;
end;
function TCnt.Scaled(K: Int64): TCnt;
begin
  Result.FA := FA * K;
  Result.FB := FB * K;
  Result.FTag := FTag;
end;
var
  GC: TCnt;
function THold.Go(N: Int64): Int64;
begin
  FC.Bump(N);
  Result := FC.Total() + Self.FC.Total();
end;
function Local(N: Int64): Int64;
var
  C, D: TCnt;
begin
  C := TCnt.Make(N);
  C.Bump(3);
  D := C.Scaled(2);
  Result := C.Total() + D.Total() + TCnt.Sum3(1, 2, N);
end;
function ByRef(var C: TCnt; const K: TCnt): Int64;
begin
  C.Bump(K.Total());
  Result := C.Total();
end;
function Glob(N: Int64): Int64;
begin
  GC := TCnt.Make(N);
  GC.Bump(1);
  Result := GC.Total();
end;
var
  H: THold;
  L: TCnt;
begin
  WriteLn(Local(5));
  WriteLn(Glob(9));
  L := TCnt.Make(4);
  WriteLn(ByRef(L, GC), ' ', L.Total());
  H := THold.Create();
  H.FC := TCnt.Make(2);
  WriteLn(H.Go(10));
  H.Free();
end.
