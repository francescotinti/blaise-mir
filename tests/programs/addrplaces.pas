program addrplaces;
uses SysUtils, Generics.Collections;
type
  TWord = record
    V: Int64;
  end;
  PWord2 = ^TWord;
  TCtx = record
    A, B: Int64;
  end;
  TFib = record
    Id: Int64;
    Ctx: TCtx;
  end;
  PFib = ^TFib;
  TFrame = record
    Nodes: TList<Int64>;
    Name: string;
    Idx: Int64;
  end;
  PFrame = ^TFrame;
  TWorker = class
    N: Int64;
    Park: TWord;
  end;
  THolder = record
    Pad: Int32;
    A: TWord;
  end;
var
  GHold: THolder;
  GFib: TFib;
function Peek(P: PWord2): Int64;
begin
  Result := P^.V;
end;
function CtxSum(C: Pointer): Int64;
begin
  Result := Int64(C);
end;
function FrameIdx(F: PFrame): Int64;
begin
  Result := F^.Idx + F^.Nodes.Count + Length(F^.Name);
end;
function ViaFib(F: PFib): Boolean;
begin
  Result := CtxSum(@F^.Ctx) - CtxSum(F) = 8;
end;
function ViaWorker(W: TWorker): Int64;
begin
  W.Park.V := 41;
  Result := Peek(@W.Park) + 1;
end;
function ViaFrame(L: TList<Int64>; I: Int64): Int64;
var
  Frame: TFrame;
begin
  Frame.Nodes := L;
  Frame.Name := 'f' + IntToStr(I);
  Frame.Idx := I + 1;
  Result := FrameIdx(@Frame);
end;
function ViaGlobal(): Int64;
begin
  GHold.A.V := 5;
  Result := Peek(@GHold.A) + (Int64(@GHold.A) - Int64(@GHold)) + (CtxSum(@GFib.Ctx) - CtxSum(@GFib));
end;
function ViaString(const S: string; N: Int64): Int64;
var
  Buf: string;
  P: PByte;
begin
  Buf := S + S;
  P := PByte(@Buf[N]);
  Result := P^;
  P := PByte(@Buf[Length(S)]);
  Result := Result * 256 + P^;
end;
var
  W: TWorker;
  L: TList<Int64>;
begin
  W := TWorker.Create();
  WriteLn(ViaWorker(W));
  W.Free();
  WriteLn(ViaFib(@GFib));
  L := TList<Int64>.Create();
  L.Add(3);
  WriteLn(ViaFrame(L, 10));
  L.Free();
  WriteLn(ViaGlobal());
  WriteLn(ViaString('abcd', 2));
end.
