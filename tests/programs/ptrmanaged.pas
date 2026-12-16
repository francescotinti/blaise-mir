program ptrmanaged;

{ Strings and objects read and written through typed pointers: the place
  pointed at holds a reference, as a field does. }

uses
  SysUtils, Classes;

type
  TItem = class
    N: Int64;
    destructor Destroy; override;
  end;

var
  GFreed: Int64;

destructor TItem.Destroy;
begin
  GFreed := GFreed + 1;
  inherited Destroy();
end;

function Mk(N: Int64): string;
begin
  Result := IntToStr(N) + 'x';
end;

function MkObj(N: Int64): TItem;
begin
  Result := TItem.Create();
  Result.N := N;
end;

function Rd(P: Pointer; I: Int64): string;
var
  S: ^string;
begin
  S := P + I * 8;
  Result := S^;
end;

procedure Wr(P: Pointer; I: Int64; const V: string);
var
  S: ^string;
begin
  S := P + I * 8;
  S^ := V;
end;

procedure Cp(P: Pointer; I, J: Int64);
var
  A, B: ^string;
begin
  A := P + I * 8;
  B := P + J * 8;
  A^ := B^;
end;

procedure WrCalls(P: Pointer; N: Int64);
var
  S: ^string;
begin
  S := P;
  S^ := IntToStr(N);
  S^ := Mk(N);
  S^ := S^ + '!';
end;

function Len(P: Pointer): Int64;
var
  S: ^string;
begin
  S := P;
  Result := Length(S^);
  if S^ = '7x!' then
    Result := Result + 100;
end;

procedure WrObj(P: Pointer; O: TItem);
var
  S: ^TItem;
begin
  S := P;
  S^ := O;
end;

procedure WrObjCall(P: Pointer; N: Int64);
var
  S: ^TItem;
begin
  S := P;
  S^ := MkObj(N);
end;

function RdObj(P: Pointer): TItem;
var
  S: ^TItem;
begin
  S := P;
  Result := S^;
end;

function SumObj(P: Pointer): Int64;
var
  S: ^TItem;
begin
  S := P;
  Result := 0;
  if S^ <> nil then
    Result := S^.N;
end;

procedure Clear(P: Pointer; ACount: Int64);
var
  S: ^string;
  I: Int64;
begin
  for I := 0 to ACount - 1 do
  begin
    S := P + I * 8;
    S^ := '';
  end;
end;

procedure Lists();
var
  L: TStringList;
  I: Int64;
begin
  { the string list keeps its strings in a block it reads and writes this
    way }
  L := TStringList.Create();
  for I := 1 to 20 do
    L.Add(Mk(I * 7 mod 13));
  L.Insert(3, 'in');
  L.Delete(0);
  L[5] := 'put';
  L.Sort();
  Write(L.Count, ':');
  for I := 0 to L.Count - 1 do
    Write(' ', L[I]);
  WriteLn();
  WriteLn(L.IndexOf('put'), ' ', Length(L.Text));
  L.Clear();
  L.Add('last');
  L.Free();
end;

var
  Buf: Pointer;
  O: TItem;
begin
  Buf := GetMem(64);
  ZeroMem(Buf, 64);
  Wr(Buf, 0, 'abc' + IntToStr(1));
  Cp(Buf, 1, 0);
  WrCalls(Buf + 16, 7);
  WriteLn(Rd(Buf, 1), ' ', Rd(Buf, 2), ' ', Len(Buf), ' ', Len(Buf + 16));
  Clear(Buf, 3);
  O := MkObj(5);
  WrObj(Buf + 24, O);
  O := nil;
  WriteLn(SumObj(Buf + 24), ' ', GFreed);
  WrObjCall(Buf + 24, 9);
  WriteLn(SumObj(Buf + 24), ' ', GFreed);
  O := RdObj(Buf + 24);
  WrObj(Buf + 24, nil);
  WriteLn(O.N, ' ', GFreed);
  O := nil;
  WriteLn(GFreed);
  FreeMem(Buf);
  Lists();
end.
