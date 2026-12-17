program threadobj;
uses SysUtils;
type
  TW = class
    N: Int64;
    destructor Destroy; override;
  end;
  THdr = record
    Name: string;
    Size: Int64;
  end;
  THold = class
    FH: THdr;
    procedure Load(V: Int64);
  end;
function c_fcntl(AFd, ACmd: Int32): Int32; cdecl; varargs; external name 'fcntl';
threadvar
  GTL: TW;
destructor TW.Destroy;
begin
  WriteLn('w gone ', N);
  inherited Destroy();
end;
function Cur(): TW;
begin
  if GTL <> nil then
    Result := GTL
  else
    Result := nil;
end;
procedure SetCur(W: TW);
begin
  GTL := W;
end;
procedure Clear();
begin
  GTL := nil;
end;
function Root(X: Float64): Float64;
begin
  Result := Sqrt(X) + Sqrt(X * 4.0);
end;
function Flags(Fd: Int32): Int32;
begin
  Result := c_fcntl(Fd, 3);
  c_fcntl(Fd, 4, Result);
end;
procedure Fill(V: Int64; out H: THdr);
begin
  H.Name := 'n' + IntToStr(V);
  H.Size := V;
end;
procedure THold.Load(V: Int64);
var
  L: THdr;
begin
  Fill(V, L);
  Fill(V + 1, L);
  Fill(V + 2, FH);
  WriteLn(L.Name, ' ', FH.Name, ' ', L.Size + FH.Size);
end;
var
  W: TW;
  H: THold;
begin
  W := TW.Create();
  W.N := 4;
  SetCur(W);
  WriteLn(Cur().N);
  Clear();
  WriteLn(Cur() = nil);
  W.Free();
  WriteLn(FloatToStr(Root(4.0)));
  WriteLn(Flags(1) >= 0);
  H := THold.Create();
  H.Load(7);
  H.Load(9);
  H.Free();
end.
