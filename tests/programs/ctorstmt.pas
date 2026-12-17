program ctorstmt;
uses SysUtils;
type
  TEl = array[0..3] of UInt32;
  TPt = record
    X, Y: TEl;
  end;
  EBad = class(Exception);
  TThing = class
    FV: Int64;
    FBlock: TEl;
    FP: TPt;
    constructor Create(V: Int64);
    destructor Destroy; override;
    procedure Assign(S: TThing);
    function Sum(): Int64;
  end;
constructor TThing.Create(V: Int64);
begin
  inherited Create();
  if V < 0 then
    raise EBad.Create('bad ' + IntToStr(V));
  FV := V;
  FBlock[0] := UInt32(V);
  FBlock[3] := 7;
end;
destructor TThing.Destroy;
begin
  WriteLn('gone ', FV);
  inherited Destroy();
end;
procedure TThing.Assign(S: TThing);
var
  L: TEl;
begin
  Self.FBlock := S.FBlock;
  L := S.FBlock;
  L[1] := 9;
  FP.X := L;
  FP.Y := FBlock;
  FV := S.FV;
end;
function TThing.Sum(): Int64;
var
  I: Int32;
begin
  Result := 0;
  for I := 0 to 3 do
    Result := Result + FBlock[I] + FP.X[I] * 10 + FP.Y[I] * 100;
end;
procedure Decode(V: UInt32; out P: TPt);
var
  X, Y: TEl;
  I: Int32;
begin
  for I := 0 to 3 do
  begin
    X[I] := V + UInt32(I);
    Y[I] := V * 2;
  end;
  P.X := X;
  P.Y := Y;
end;
procedure Try1(V: Int64);
begin
  try
    TThing.Create(V);
    WriteLn('made ', V);
  except
    on E: EBad do
      WriteLn('caught ', E.Message);
  end;
end;
var
  A, B: TThing;
  P: TPt;
begin
  Try1(3);
  Try1(-2);
  A := TThing.Create(5);
  B := TThing.Create(6);
  B.Assign(A);
  WriteLn(B.Sum());
  Decode(4, P);
  WriteLn(P.X[3] + P.Y[0]);
  A.Free();
  B.Free();
end.
