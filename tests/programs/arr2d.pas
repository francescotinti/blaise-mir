program arr2d;

{ An array of fixed size inside another, in a field: elements written and
  read through both indices. }

type
  TTable = class
  public
    FQuant: array[0..3, 0..7] of Int64;
    FSeen: array[0..3] of Boolean;
    procedure Fill(AId: Int64);
    function Total(AId: Int64): Int64;
    function At(AId, AIndex: Int64): Int64;
    procedure Put(AId, AIndex, AValue: Int64);
  end;

const
  ZigZag: array[0..7] of Int64 = (0, 1, 5, 6, 2, 4, 7, 3);

procedure TTable.Fill(AId: Int64);
var
  I, V: Int64;
begin
  for I := 0 to 7 do
  begin
    V := I * 10 + AId;
    FQuant[AId, ZigZag[I]] := V;
  end;
  FSeen[AId] := True;
end;

function TTable.Total(AId: Int64): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to 7 do
    Result := Result + FQuant[AId, I] * (I + 1);
end;

function TTable.At(AId, AIndex: Int64): Int64;
begin
  Result := FQuant[AId, AIndex];
end;

procedure TTable.Put(AId, AIndex, AValue: Int64);
begin
  FQuant[AId, AIndex] := AValue + FQuant[AId, 0];
end;

procedure Run;
var
  T: TTable;
begin
  T := TTable.Create();
  T.Fill(0);
  T.Fill(3);
  WriteLn(T.Total(0), ' ', T.Total(3), ' ', T.Total(1));
  WriteLn(T.At(3, 5), ' ', T.FSeen[3], ' ', T.FSeen[2]);
  T.Put(2, 7, 99);
  WriteLn(T.Total(2));
  T.Free();
end;

begin
  Run();
end.
