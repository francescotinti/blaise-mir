program tail2;

{ Single cases: Format with a float, a fixed array of objects and one of
  strings as locals, Supports. }

uses
  SysUtils;

type
  IShape = interface
    function Area(N: Int64): Int64;
  end;

  INamed = interface
    function Name(): string;
  end;

  TBase = class
    Tag: Int64;
  end;

  TSquare = class(TBase, IShape)
    function Area(N: Int64): Int64;
  end;

  TBoth = class(TBase, IShape, INamed)
    function Area(N: Int64): Int64;
    function Name(): string;
  end;

  TBuf = class
    Data: string;
    destructor Destroy; override;
  end;

var
  Gone: Int64;

destructor TBuf.Destroy;
begin
  Gone := Gone * 10 + Length(Data);
  inherited Destroy();
end;

function TSquare.Area(N: Int64): Int64;
begin
  Result := N * N + Tag;
end;

function TBoth.Area(N: Int64): Int64;
begin
  Result := N * 3 + Tag;
end;

function TBoth.Name(): string;
begin
  Result := 'both' + IntToStr(Tag);
end;

function Fmt(V: Float64; D: Int64): string;
begin
  Result := Format('%.' + IntToStr(D) + 'f', [V]) + Format('|%d %s %g', [D, 'x', V * 2]);
end;

function Ask(O: TBase): string;
var
  S: IShape;
  N: INamed;
begin
  Result := '';
  if Supports(O, IShape, S) then
    Result := Result + IntToStr(S.Area(4));
  if Supports(O, INamed, N) then
  begin
    Result := Result + ' ' + N.Name();
    Exit
  end;
  Result := Result + ' unnamed';
end;

function Bufs(N: Int64): Int64;
var
  Head: string;
  A: array[0..3] of TBuf;
  Names: array[1..3] of string;
  Last: TBuf;
  I: Int64;
begin
  for I := 0 to 3 do
    A[I] := nil;
  Head := 'h' + IntToStr(N);
  for I := 1 to 3 do
  begin
    A[I] := TBuf.Create();
    A[I].Data := Copy('abcdefgh', 0, I + N);
    Names[I] := Head + A[I].Data;
  end;
  A[2] := TBuf.Create();
  A[2].Data := 'zz';
  Last := A[1];
  Result := Length(Names[1] + Names[2] + Names[3]) + Length(Last.Data);
  if N = 2 then
    Exit;
  A[3] := nil;
end;

var
  B: TBase;
  Sq: TSquare;
  Bo: TBoth;
  I: Int64;
begin
  WriteLn(Fmt(3.14159, 2), ' ', Fmt(-0.5, 0), ' ', Fmt(1e10, 1));
  B := TBase.Create();
  Sq := TSquare.Create();
  Sq.Tag := 1;
  Bo := TBoth.Create();
  Bo.Tag := 7;
  for I := 1 to 10 do
    Ask(Bo);
  WriteLn(Ask(B), ' / ', Ask(Sq), ' / ', Ask(Bo));
  B.Free();
  Sq.Free();
  Bo.Free();
  Gone := 0;
  WriteLn(Bufs(1), ' ', Gone);
  Gone := 0;
  WriteLn(Bufs(2), ' ', Gone);
end.
