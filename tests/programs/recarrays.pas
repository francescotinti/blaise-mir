program recarrays;

{ A routine that resizes arrays of two record types with counted fields,
  one of them holding records of its own. }

uses
  SysUtils;

type
  TPart = record
    Kind: Int64;
    Sym: string;
  end;

  TLine = record
    Name: string;
    A, B: TPart;
    Count: Int64;
  end;

  TReloc = record
    Offset: Int64;
    Target: string;
  end;

function Build(N: Int64): string;
var
  Lines: array of TLine;
  Relocs: array of TReloc;
  I: Int64;
begin
  SetLength(Lines, 0);
  SetLength(Relocs, 0);
  SetLength(Lines, N);
  for I := 0 to N - 1 do
  begin
    Lines[I].Name := 'l' + IntToStr(I);
    Lines[I].A.Sym := 'a' + IntToStr(I);
    Lines[I].B.Sym := 'b' + IntToStr(I * 2);
    Lines[I].Count := I;
  end;
  SetLength(Relocs, N * 2);
  for I := 0 to N * 2 - 1 do
  begin
    Relocs[I].Offset := I * 4;
    Relocs[I].Target := 't' + IntToStr(I);
  end;
  { growing keeps the elements, shrinking releases the ones cut off }
  SetLength(Lines, N + 3);
  SetLength(Relocs, N);
  Result := Lines[N - 1].Name + Lines[N - 1].A.Sym + Lines[N - 1].B.Sym +
    '/' + Relocs[N - 1].Target + '/' + IntToStr(Length(Lines)) + ',' + IntToStr(Length(Relocs)) +
    '[' + Lines[N + 2].Name + ']';
  SetLength(Lines, 1);
  Result := Result + Lines[0].A.Sym;
  SetLength(Relocs, 0);
end;

var
  I: Int64;
begin
  for I := 1 to 30 do
    Build(I);
  WriteLn(Build(4));
end.
