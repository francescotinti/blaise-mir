program cdeclptr;
uses SysUtils;
type
  TFnAdd = function(A: Int64; B: Int32): Int64; cdecl;
  TFnPtr = function(P: Pointer): Pointer; cdecl;
  TProcNote = procedure(N: Int64); cdecl;
var
  GAdd: TFnAdd;
  GPtr: TFnPtr;
  GNote: TProcNote;
function AddC(A: Int64; B: Int32): Int64; cdecl;
begin
  Result := A + B;
end;
function PtrC(P: Pointer): Pointer; cdecl;
begin
  Result := P;
end;
procedure NoteC(N: Int64); cdecl;
begin
  WriteLn('note ', N);
end;
function Wrap(A: Int64; B: Int32): Int32;
begin
  Result := Int32(GAdd(A, B));
end;
function Use(N: Int64): Int64;
var
  L: TFnAdd;
  P: Pointer;
begin
  L := GAdd;
  P := GPtr(Pointer(N));
  GNote(N);
  Result := L(N, 3) + GAdd(N, -1) + Int64(P) + Wrap(N, 2);
end;
begin
  GAdd := @AddC;
  GPtr := @PtrC;
  GNote := @NoteC;
  WriteLn(Use(10));
end.
