program forinarr;

{ for-in over arrays: an open-array parameter, elements that are records
  (plain, and with counted fields), and a dynamic array a call returns,
  which is worked out once and given back when the loop ends. }

uses SysUtils;

type
  TRect = record
    X, Y, W, H: Int32;
  end;

  TNamed = record
    Name: string;
    N: Int64;
  end;

  TRects = array of TRect;
  TNames = array of TNamed;

var
  Made: Int64;

function Area(const A: array of TRect): Int64;
var
  R: TRect;
begin
  Result := 0;
  for R in A do
    Result := Result + R.W * R.H;
end;

function Join(const A: array of string): string;
var
  S: string;
begin
  Result := '';
  for S in A do
    Result := Result + S + ';';
end;

function Sum(const A: array of Int32): Int64;
var
  V: Int32;
begin
  Result := 0;
  for V in A do
  begin
    if V < 0 then
      Break;
    Result := Result + V;
  end;
end;

function Labels(const A: array of TNamed): string;
var
  E: TNamed;
begin
  Result := '';
  for E in A do
    Result := Result + E.Name + '=' + IntToStr(E.N) + ' ';
end;

function MakeNames(N: Int64): TNames;
var
  I: Int64;
begin
  Made := Made + 1;
  SetLength(Result, N);
  for I := 0 to N - 1 do
  begin
    Result[I].Name := 'n' + IntToStr(I);
    Result[I].N := I * I;
  end;
end;

function MakeRects(N: Int64): TRects;
var
  I: Int64;
begin
  Made := Made + 1;
  SetLength(Result, N);
  for I := 0 to N - 1 do
  begin
    Result[I].W := Int32(I + 1);
    Result[I].H := 2;
  end;
end;

function MakeWords(): array of string;
begin
  Made := Made + 1;
  SetLength(Result, 3);
  Result[0] := 'a' + IntToStr(Made);
  Result[1] := 'b';
  Result[2] := 'c' + IntToStr(Made);
end;

function FirstBig(N: Int64): string;
var
  E: TNamed;
begin
  Result := 'none';
  for E in MakeNames(N) do
    if E.N > 3 then
    begin
      Result := E.Name;
      Break;
    end;
end;

procedure Run;
var
  Rs: TRects;
  Fixed: array[1..3] of TNamed;
  Ns: TNames;
  R: TRect;
  E: TNamed;
  S: string;
  T: Int64;
begin
  SetLength(Rs, 3);
  Rs[0].W := 2; Rs[0].H := 3;
  Rs[1].W := 4; Rs[1].H := 5;
  Rs[2].W := 1; Rs[2].H := 1;
  WriteLn(Area(Rs));
  WriteLn(Join(['x', 'y' + IntToStr(2), 'z']));
  WriteLn(Sum([1, 2, 3, -1, 100]));
  T := 0;
  for R in Rs do
    T := T + R.W;
  WriteLn(T);
  Fixed[1].Name := 'one' + IntToStr(1); Fixed[1].N := 1;
  Fixed[2].Name := 'two'; Fixed[2].N := 2;
  Fixed[3].Name := 'three' + IntToStr(3); Fixed[3].N := 3;
  for E in Fixed do
    Write(E.Name, ':', E.N, ' ');
  WriteLn();
  WriteLn(Labels(Fixed));
  Ns := MakeNames(3);
  for E in Ns do
    Write(E.Name, ' ');
  WriteLn();
  WriteLn(Labels(Ns));
  for E in MakeNames(4) do
    Write(E.Name, '/', E.N, ' ');
  WriteLn();
  T := 0;
  for R in MakeRects(5) do
    T := T + R.W * R.H;
  WriteLn(T);
  for S in MakeWords() do
    Write(S, ' ');
  WriteLn();
  WriteLn(FirstBig(6), ' ', FirstBig(1));
  WriteLn(Made);
end;

begin
  Run();
end.
