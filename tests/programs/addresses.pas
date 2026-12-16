program addresses;
{ @X: the address of a local, a var parameter, a module-level variable, a
  field and an element of a dynamic array, read and written through. }

uses
  SysUtils, Classes;

type
  PInt64 = ^Int64;
  PByte = ^Byte;

  TBox = class
  public
    Count: Int64;
    Flag: Byte;
    procedure Twice();
  end;

var
  Total: Int64;
  Mark: Byte = 7;

procedure AddTo(P: PInt64; ABy: Int64);
begin
  P^ := P^ + ABy;
end;

procedure SetByte(P: PByte; AValue: Byte);
begin
  P^ := AValue;
end;

procedure TBox.Twice();
begin
  AddTo(@Count, Count);
  SetByte(@Flag, 200);
end;

procedure Locals();
var
  N: Int64;
  B: Byte;
  I: Int64;
begin
  N := 5;
  B := 1;
  for I := 1 to 3 do
    AddTo(@N, I);
  SetByte(@B, 250);
  WriteLn(N, ' ', B);
end;

procedure ByVar(var AValue: Int64);
begin
  AddTo(@AValue, 100);
end;

procedure Globals();
begin
  AddTo(@Total, 40);
  AddTo(@Total, 2);
  SetByte(@Mark, Mark + 1);
  WriteLn(Total, ' ', Mark);
end;

procedure Fields();
var
  Box: TBox;
begin
  Box := TBox.Create();
  Box.Count := 21;
  Box.Twice();
  AddTo(@Box.Count, 1);
  WriteLn(Box.Count, ' ', Box.Flag);
  Box.Free();
end;

procedure Elements();
var
  A: array of Int64;
  I: Int64;
begin
  SetLength(A, 4);
  for I := 0 to 3 do
    A[I] := I * 10;
  AddTo(@A[2], 5);
  AddTo(@A[0], 1);
  WriteLn(A[0], ' ', A[1], ' ', A[2], ' ', A[3]);
  try
    AddTo(@A[4], 1);
  except
    on E: Exception do
      WriteLn('out of range: ', E.ClassName);
  end;
end;

var
  X: Int64;
begin
  Locals();
  X := 1;
  ByVar(X);
  WriteLn(X);
  Globals();
  Fields();
  Elements();
end.
