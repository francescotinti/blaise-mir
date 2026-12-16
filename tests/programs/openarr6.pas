program openarr6;
uses SysUtils;
type
  TOp = class
    V: Int64;
    constructor Create(AV: Int64);
    destructor Destroy; override;
  end;
  TB = class
    Tot: Int64;
    FKeep: TOp;
    function R(AV: Int64): TOp;
    function Call(const AName: string; const AOps: array of TOp): Int64;
    function Use(A: TOp; N: Int64): Int64;
    function Call2(AFirst: TOp; const AOps: array of TOp; ALast: TOp): Int64;
    function Use2(N: Int64): Int64;
  end;
constructor TOp.Create(AV: Int64);
begin
  V := AV;
end;
destructor TOp.Destroy;
begin
  WriteLn('free ', V);
  inherited Destroy();
end;
function TB.R(AV: Int64): TOp;
begin
  Result := TOp.Create(AV);
end;
function TB.Call(const AName: string; const AOps: array of TOp): Int64;
var
  I: Int64;
begin
  Result := Length(AName);
  for I := 0 to High(AOps) do
    Result := Result + AOps[I].V;
  WriteLn('called ', Result);
end;
function TB.Use(A: TOp; N: Int64): Int64;
var
  L: TOp;
begin
  L := TOp.Create(N * 100);
  Result := Call('nm', [A, R(N), L, FKeep, TOp.Create(N + 50)]);
  WriteLn('after');
  Inc(Tot, Result);
  Inc(Self.Tot);
end;
function TB.Call2(AFirst: TOp; const AOps: array of TOp; ALast: TOp): Int64;
begin
  Result := AFirst.V + ALast.V + Call('x', AOps);
end;
function TB.Use2(N: Int64): Int64;
begin
  Result := Call2(R(N + 10), [R(N + 20), R(N + 30), R(Call('y', [R(N + 60)]))], R(N + 40));
  WriteLn('after2');
  Result := Result + Call('e', []);
end;
var
  B: TB;
  A: TOp;
begin
  B := TB.Create();
  B.FKeep := TOp.Create(7);
  A := TOp.Create(1);
  WriteLn(B.Use(A, 2), ' ', B.Use(A, 3), ' ', B.Tot);
  WriteLn(B.Use2(1000));
  A.Free();
  B.FKeep.Free();
  B.Free();
end.
