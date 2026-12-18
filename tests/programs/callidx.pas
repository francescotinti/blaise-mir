program callidx;

{ An element of the array a call returns, and a field of it; a list
  written between brackets that becomes a dynamic array: of strings made on
  the spot, of records calls return. }

uses SysUtils;

type
  TPos = record
    Line, Col: Int32;
  end;

  TSel = record
    Caret, Anchor: TPos;
  end;

  TScene = record
    Name: string;
    W, H: Int32;
  end;

  TEditor = class
  public
    FSels: array of TSel;
    FAsked: Int64;
    function Selections(): array of TSel;
    function CaretPos(AIndex: Int64): TPos;
    function AnchorLine(AIndex: Int64): Int32;
  end;

function TEditor.Selections(): array of TSel;
begin
  FAsked := FAsked + 1;
  Result := FSels;
end;

function TEditor.CaretPos(AIndex: Int64): TPos;
begin
  Result := Selections()[AIndex].Caret;
end;

function TEditor.AnchorLine(AIndex: Int64): Int32;
begin
  Result := Selections()[AIndex].Anchor.Line;
end;

function Scene(const AName: string; AW, AH: Int32): TScene;
begin
  Result.Name := AName + '!';
  Result.W := AW;
  Result.H := AH;
end;

function Scenes(): array of TScene;
begin
  Result := [
    Scene('one', 1, 2),
    Scene('two', 3, 4),
    Scene('three', 5, 6)];
end;

function Names(const N: string): string;
var
  L: array of string;
  I: Int64;
begin
  L := [N + '.pas', N + '.pp', 'x', UpperCase(N) + '.inc'];
  Result := '';
  for I := 0 to Length(L) - 1 do
    Result := Result + L[I] + ' ';
end;

procedure Run;
var
  E: TEditor;
  P: TPos;
  S: TScene;
  All: array of TScene;
begin
  E := TEditor.Create();
  SetLength(E.FSels, 2);
  E.FSels[0].Caret.Line := 3; E.FSels[0].Caret.Col := 4;
  E.FSels[1].Caret.Line := 7; E.FSels[1].Caret.Col := 8;
  E.FSels[1].Anchor.Line := 9;
  P := E.CaretPos(1);
  WriteLn(P.Line, ' ', P.Col, ' ', E.AnchorLine(1), ' ', E.CaretPos(0).Col, ' ', E.FAsked);
  All := Scenes();
  for S in All do
    Write(S.Name, ' ', S.W * S.H, ' ');
  WriteLn();
  WriteLn(Names('unit'));
  E.Free();
end;

begin
  Run();
end.
