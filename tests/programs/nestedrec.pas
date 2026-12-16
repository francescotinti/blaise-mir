program nestedrec;

{ Records that hold records with counted fields: copied, passed, returned,
  kept in a local when an exception passes through. }

uses
  SysUtils;

type
  TPart = record
    Kind: Int64;
    Sym: string;
    Disp: Int64;
  end;

  TLine = record
    Kind: Int64;
    Name: string;
    A, B: TPart;
    Count: Int64;
    Raw: string;
  end;

function MakePart(N: Int64): TPart;
begin
  Result.Kind := N;
  Result.Sym := 'sym' + IntToStr(N);
  Result.Disp := N * 8;
end;

function MakeLine(N: Int64): TLine;
begin
  Result.Kind := N;
  Result.Name := 'line' + IntToStr(N);
  Result.A := MakePart(N);
  Result.B := MakePart(N + 1);
  Result.Count := 2;
  Result.Raw := Result.Name + ' ' + Result.A.Sym + ',' + Result.B.Sym;
end;

function Show(const L: TLine): string;
begin
  Result := L.Name + '[' + L.A.Sym + ':' + IntToStr(L.A.Disp) + ' ' + L.B.Sym + '] ' + L.Raw;
end;

function ByValue(L: TLine): Int64;
begin
  L.A.Sym := L.A.Sym + '!';
  L.B := L.A;
  Result := Length(L.A.Sym) + Length(L.B.Sym) + Length(L.Name);
end;

function Swap(N: Int64): string;
var
  L, M: TLine;
  P: TPart;
begin
  L := MakeLine(N);
  M := L;
  P := M.A;
  M.A := M.B;
  M.B := P;
  M.Name := 'swapped';
  Result := Show(L) + ' / ' + Show(M) + ' ' + IntToStr(ByValue(M));
end;

function Risky(N: Int64): string;
var
  L: TLine;
begin
  L := MakeLine(N);
  if N > 5 then
    raise Exception.Create('bad ' + L.B.Sym);
  Result := L.A.Sym;
end;

function Guarded(N: Int64): string;
begin
  try
    Result := Risky(N);
  except
    on E: Exception do
      Result := E.Message;
  end;
end;

var
  I: Int64;
begin
  for I := 1 to 40 do
    Swap(I);
  WriteLn(Swap(3));
  WriteLn(Guarded(2), ' ', Guarded(8));
end.
