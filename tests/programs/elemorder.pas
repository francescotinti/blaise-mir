program elemorder;
{ Arr[I] := V where the index, the value or both run code: the order in
  which upstream evaluates them, which a program can see.  Fixed and dynamic
  arrays; a local, a module-level one, a field, a field of an object and of a
  record, a parameter by reference, an element of an array; a value that
  changes the variable the index reads; an index out of range. }
uses
  SysUtils;

type
  TCells = array[0..3] of Int;
  TGrid = array[0..2] of TCells;
  TRec = record
    Tag: Int;
    Cells: TCells;
  end;
  TBox = class
    Cells: TCells;
    Names: array[0..3] of string;
    Dyn: array of Int;
    Words: array of string;
    Grid: TGrid;
    procedure Put();
    procedure Nested();
    procedure NestedOutOfRange();
  end;

var
  Glob: TCells;
  GlobNames: array[0..3] of string;
  GlobDyn: array of Int;
  GlobWords: array of string;
  GlobRows: array[0..2] of array of Int;
  G, H: Int;

function Idx(AValue: Int): Int;
begin
  WriteLn('  index ', AValue);
  Result := AValue;
end;

function Val(AValue: Int): Int;
begin
  WriteLn('  value ', AValue);
  Result := AValue;
end;

function Name(AValue: Int): string;
begin
  WriteLn('  name ', AValue);
  Result := 'n' + IntToStr(AValue);
end;

{ changes the variables an index reads }
function Next(AValue: Int): Int;
begin
  G := G + 1;
  H := H + 1;
  Result := AValue;
end;

function NextName(AValue: Int): string;
begin
  G := G + 1;
  H := H + 1;
  Result := 'x' + IntToStr(AValue);
end;

{ empties the array the statement is writing to }
function Shrink(AValue: Int): string;
begin
  SetLength(GlobWords, 0);
  WriteLn('  shrink ', AValue);
  Result := 's' + IntToStr(AValue);
end;

{ frees the inner array the statement is writing to }
function Drop(AValue: Int): Int;
begin
  GlobRows[1] := nil;
  WriteLn('  drop ', AValue);
  Result := AValue;
end;

procedure Show(const ATitle: string; const ACells: TCells);
begin
  WriteLn(ATitle, ': ', ACells[0], ' ', ACells[1], ' ', ACells[2], ' ', ACells[3]);
end;

procedure TBox.Put();
begin
  WriteLn('field of Self');
  Cells[Idx(1)] := Val(10);
  Cells[Idx(2)] := 11;
  Cells[3] := Val(12);
  Names[Idx(1)] := Name(13);
  G := 0;
  Cells[G] := Next(14);
  Show('cells', Cells);
  WriteLn(Names[1]);
  SetLength(Dyn, 4);
  Dyn[Idx(1)] := Val(15);
  G := 2;
  Dyn[G] := Next(16);
  WriteLn(Dyn[1], ' ', Dyn[2], ' ', Dyn[3]);
  SetLength(Words, 4);
  Words[Idx(1)] := Name(17);
  G := 2;
  Words[G] := NextName(18);
  WriteLn('[', Words[1], '] [', Words[2], '] [', Words[3], ']');
end;

procedure TBox.Nested();
var
  I, J: Int;
begin
  WriteLn('element of an array that is an element');
  Grid[1][2] := Val(74);
  Grid[2][Idx(3)] := Val(75);
  Grid[0][Idx(1)] := 76;
  G := 0;
  H := 0;
  Grid[G][H] := Next(77);
  G := 1;
  Grid[G][Idx(3)] := Next(78);
  for I := 0 to 2 do
  begin
    for J := 0 to 3 do
      Write(Grid[I][J], ' ');
    WriteLn();
  end;
end;

procedure TBox.NestedOutOfRange();
begin
  G := 2;
  try
    { the value moves the outer index out of range: it is read after the value }
    Grid[G][1] := Next(101);
  except
    on E: Exception do WriteLn('outer index after the value: ', E.Message);
  end;
  try
    Grid[1][Idx(4)] := Val(102);
  except
    on E: Exception do WriteLn('inner index: ', E.Message);
  end;
end;

procedure ByRef(var ACells: TCells);
begin
  WriteLn('parameter by reference');
  ACells[Idx(1)] := Val(20);
  G := 2;
  ACells[G] := Next(21);
end;

procedure Fixed();
var
  Loc: TCells;
  LocNames: array[0..3] of string;
  Rec: TRec;
  Box: TBox;
  I: Int;
begin
  for I := 0 to 3 do
  begin
    Loc[I] := 0;
    Glob[I] := 0;
    Rec.Cells[I] := 0;
  end;
  WriteLn('local');
  Loc[Idx(1)] := Val(30);
  Loc[Idx(2)] := 31;
  Loc[3] := Val(32);
  G := 0;
  Loc[G] := Next(33);
  Show('local', Loc);
  LocNames[Idx(1)] := Name(34);
  G := 2;
  LocNames[G] := NextName(35);
  WriteLn('[', LocNames[1], '] [', LocNames[2], '] [', LocNames[3], ']');
  WriteLn('module level');
  Glob[Idx(1)] := Val(40);
  G := 2;
  Glob[G] := Next(41);
  Show('module', Glob);
  GlobNames[Idx(1)] := Name(42);
  G := 2;
  GlobNames[G] := NextName(43);
  WriteLn('[', GlobNames[1], '] [', GlobNames[2], '] [', GlobNames[3], ']');
  WriteLn('field of a record');
  Rec.Cells[Idx(1)] := Val(50);
  G := 2;
  Rec.Cells[G] := Next(51);
  Show('record', Rec.Cells);
  ByRef(Loc);
  Show('by reference', Loc);
  Box := TBox.Create();
  Box.Put();
  WriteLn('field of an object');
  Box.Cells[Idx(0)] := Val(70);
  G := 1;
  Box.Cells[G] := Next(71);
  Show('object', Box.Cells);
  Box.Names[Idx(2)] := Name(72);
  G := 2;
  Box.Names[G] := NextName(73);
  WriteLn('[', Box.Names[2], '] [', Box.Names[3], ']');
  Box.Nested();
  Box.Free();
end;

procedure Dynamic();
var
  Loc: array of Int;
  Words: array of string;
begin
  WriteLn('dynamic, local');
  SetLength(Loc, 4);
  SetLength(Words, 4);
  Loc[Idx(1)] := Val(80);
  G := 2;
  Loc[G] := Next(81);
  WriteLn(Loc[1], ' ', Loc[2], ' ', Loc[3]);
  Words[Idx(1)] := Name(82);
  G := 2;
  Words[G] := NextName(83);
  WriteLn('[', Words[1], '] [', Words[2], '] [', Words[3], ']');
  WriteLn('dynamic, module level');
  SetLength(GlobDyn, 4);
  GlobDyn[Idx(1)] := Val(84);
  G := 2;
  GlobDyn[G] := Next(85);
  WriteLn(GlobDyn[1], ' ', GlobDyn[2], ' ', GlobDyn[3]);
end;

procedure Rows();
var
  Loc: array[0..2] of array of Int;
begin
  WriteLn('dynamic array that is an element');
  Loc[0] := [0, 0, 0, 0];
  Loc[1] := [0, 0, 0, 0];
  Loc[1][Idx(2)] := Val(86);
  G := 0;
  H := 0;
  Loc[G][H] := Next(87);
  WriteLn(Loc[1][2], ' ', Loc[0][0], ' ', Loc[1][0], ' ', Loc[0][1], ' ', Loc[1][1]);
  GlobRows[0] := [1, 2, 3, 4];
  GlobRows[1] := [5, 6, 7, 8];
  GlobRows[0][Idx(1)] := Val(88);
  { the value frees GlobRows[1]: the store goes to the array read before,
    which lives to the statement's end }
  GlobRows[1][2] := Drop(89);
  WriteLn(GlobRows[0][1], ' ', Length(GlobRows[1]));
  try
    GlobRows[0][Idx(7)] := Val(90);
  except
    on E: Exception do WriteLn('inner dynamic: ', E.Message);
  end;
end;

procedure OutOfRange();
var
  Loc: TCells;
  LocNames: array[0..3] of string;
  Box: TBox;
begin
  WriteLn('out of range');
  try
    Loc[Idx(4)] := Val(90);
  except
    on E: Exception do WriteLn('local: ', E.Message);
  end;
  try
    LocNames[Idx(5)] := Name(91);
  except
    on E: Exception do WriteLn('local strings: ', E.Message);
  end;
  try
    Glob[Idx(6)] := Val(92);
  except
    on E: Exception do WriteLn('module: ', E.Message);
  end;
  try
    GlobNames[Idx(7)] := Name(93);
  except
    on E: Exception do WriteLn('module strings: ', E.Message);
  end;
  Box := TBox.Create();
  try
    Box.Cells[Idx(8)] := Val(94);
  except
    on E: Exception do WriteLn('object: ', E.Message);
  end;
  try
    Box.Names[Idx(9)] := Name(95);
  except
    on E: Exception do WriteLn('object strings: ', E.Message);
  end;
  G := 4;
  try
    LocNames[G] := NextName(96);
  except
    on E: Exception do WriteLn('variable index: ', E.Message);
  end;
  SetLength(GlobWords, 4);
  try
    GlobWords[Idx(1)] := Shrink(97);
  except
    on E: Exception do WriteLn('emptied by the value: ', E.Message);
  end;
  SetLength(GlobWords, 4);
  try
    GlobWords[Idx(9)] := Name(98);
  except
    on E: Exception do WriteLn('dynamic: ', E.Message);
  end;
  WriteLn(Length(GlobWords));
  Box.NestedOutOfRange();
  Box.Free();
end;

begin
  Fixed();
  Dynamic();
  Rows();
  OutOfRange();
end.
