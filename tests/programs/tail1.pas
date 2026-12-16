program tail1;

{ Single cases: UpCase of a call's result (upstream loses the string, and
  so does the IR), a string from an external routine, the address of a
  record of the frame and of an element of an array held by another object. }

uses
  SysUtils;

type
  TSpec = record
    Sec: Int64;
    NSec: Int64;
  end;
  PSpec = ^TSpec;

  TBuf = class
    Bytes: array of Byte;
    Count: Int64;
    procedure Add(B: Byte);
    procedure AppendBuf(ASrc: TBuf);
    function Sum(): Int64;
  end;

function _DoubleToStr(V: Float64): string; external name '_DoubleToStr';
procedure _cw_memcpy(Dst, Src: Pointer; N: Int64); external name 'memcpy';

procedure TBuf.Add(B: Byte);
begin
  if Count >= Length(Bytes) then
    SetLength(Bytes, Count * 2 + 4);
  Bytes[Count] := B;
  Count := Count + 1;
end;

procedure TBuf.AppendBuf(ASrc: TBuf);
var
  N, NewCap: Int64;
begin
  N := ASrc.Count;
  if N = 0 then Exit;
  if Count + N > Length(Bytes) then
  begin
    NewCap := Length(Bytes);
    if NewCap < 16 then NewCap := 16;
    while Count + N > NewCap do
      NewCap := NewCap * 2;
    SetLength(Bytes, NewCap);
  end;
  _cw_memcpy(@Bytes[Count], @ASrc.Bytes[0], N);
  Count := Count + N;
end;

function TBuf.Sum(): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to Count - 1 do
    Result := Result * 3 + Bytes[I];
end;

function Mk(N: Int64): string;
begin
  Result := 'ab' + IntToStr(N);
end;

function Up(N: Int64): string;
begin
  Result := UpCase(Mk(N)) + UpCase('q');
end;

function Raw(V: Float64): string;
begin
  Result := _DoubleToStr(V);
end;

procedure Fill(P: PSpec; N: Int64);
begin
  P^.Sec := N;
  P^.NSec := N * 7;
end;

function Clock(N: Int64): Int64;
var
  Ts: TSpec;
begin
  Ts.Sec := 0;
  Ts.NSec := 0;
  Fill(@Ts, N);
  Result := Ts.Sec * 1000 + Ts.NSec;
end;

function Bufs(N: Int64): Int64;
var
  A, B: TBuf;
  I: Int64;
begin
  A := TBuf.Create();
  B := TBuf.Create();
  for I := 1 to N do
    A.Add(I);
  for I := 1 to N * 3 do
    B.Add(I + 100);
  A.AppendBuf(B);
  A.AppendBuf(A);
  Result := A.Sum() mod 1000003 + A.Count;
  A.Free();
  B.Free();
end;

var
  I: Int64;
begin
  for I := 1 to 20 do
  begin
    Up(I);
    Raw(I * 0.5);
    Bufs(I);
  end;
  WriteLn(Up(3), ' ', Raw(1.5), ' ', Raw(-0.125));
  WriteLn(Clock(5), ' ', Bufs(4), ' ', Bufs(9));
end.
