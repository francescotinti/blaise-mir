{ The address of a thread variable and of a string result, Inc and Dec of a
  thread variable, and a string a method returned taken as a bare address:
  the shapes the runtime's own units are written in. }
program threadplaces;
type
  TSrc = class
    function Name(I: Int32): string; virtual;
  end;
var
  G: TSrc;
  GCount: Int;
threadvar
  TCount: Int;
  TAnchor: Int64;

function TSrc.Name(I: Int32): string;
begin
  Result := 'n' + IntToStr(I);
end;

function AsPtr(I: Int32): Pointer;
begin
  Result := Pointer(G.Name(I));
end;

function Adopt(P: Pointer): string;
var
  Slot: ^Pointer;
begin
  Result := '';
  if P = nil then Exit;
  Slot := Pointer(@Result);
  Slot^ := P;
end;

function Tid: Int64;
begin
  Result := Int64(UInt(@TAnchor));
end;

procedure Bump;
begin
  Inc(GCount);
  Inc(TCount);
  Dec(GCount);
  Dec(TCount);
  Inc(TCount);
end;

var
  S: string;
begin
  G := TSrc.Create();
  S := Adopt(AsPtr(7));
  WriteLn(S);
  Bump();
  WriteLn(GCount, ' ', TCount, ' ', Tid() <> 0);
  G.Free();
end.
