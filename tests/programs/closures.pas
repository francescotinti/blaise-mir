program closures;

{ Closures that share nothing with the routine they are written in, or Self
  alone: passed to Sort where they are written. }

uses
  SysUtils, Generics.Collections;

type
  TKeep = class
    Hits: Int64;
    Low: Int64;
    function Sorted(N: Int64): string;
    function Twice(N: Int64): Int64;
    function Guarded(N: Int64): Int64;
  end;

function Show(L: TList<Int64>): string;
var
  I: Int64;
begin
  Result := '';
  for I := 0 to L.Count - 1 do
    Result := Result + IntToStr(L[I]) + ' ';
end;

function Plain(N: Int64): string;
var
  L: TList<Int64>;
  I: Int64;
begin
  L := TList<Int64>.Create();
  try
    for I := 1 to N do
      L.Add((I * 7919) mod 31);
    L.Sort(function(A, B: Int64): Int32
      begin
        if A < B then Result := -1
        else if A > B then Result := 1
        else Result := 0;
      end);
    Result := Show(L);
  finally
    L.Free();
  end;
end;

function TKeep.Sorted(N: Int64): string;
var
  L: TList<Int64>;
  I: Int64;
begin
  L := TList<Int64>.Create();
  try
    for I := 1 to N do
      L.Add((I * 104729) mod 17);
    L.Sort(function(A, B: Int64): Int32
      begin
        if A > B then Result := -1
        else if A < B then Result := 1
        else Result := 0;
      end);
    Hits := Hits + 1;
    Result := Show(L) + IntToStr(Hits);
  finally
    L.Free();
  end;
end;

{ two closures in one routine, the second reading a field of Self }
function TKeep.Twice(N: Int64): Int64;
var
  A, B: TList<Int64>;
  I: Int64;
begin
  A := TList<Int64>.Create();
  B := TList<Int64>.Create();
  try
    for I := 1 to N do
    begin
      A.Add((I * 31) mod 11);
      B.Add((I * 17) mod 13);
    end;
    A.Sort(function(X, Y: Int64): Int32
      begin
        if X < Y then Result := -1
        else if X > Y then Result := 1
        else Result := 0;
      end);
    B.Sort(function(X, Y: Int64): Int32
      begin
        if (X < Low) and (Y >= Low) then Result := 1
        else if (Y < Low) and (X >= Low) then Result := -1
        else if X < Y then Result := -1
        else if X > Y then Result := 1
        else Result := 0;
      end);
    Result := 0;
    for I := 0 to N - 1 do
      Result := Result * 3 + A[I] + B[I] * 2;
  finally
    A.Free();
    B.Free();
  end;
end;

function TKeep.Guarded(N: Int64): Int64;
var
  L: TList<Int64>;
begin
  L := TList<Int64>.Create();
  try
    L.Add(N);
    L.Add(2);
    L.Sort(function(A, B: Int64): Int32
      begin
        if A < B then Result := -1
        else if A > B then Result := 1
        else Result := 0;
      end);
    if N < 0 then
      raise Exception.Create('negative');
    Result := L[0];
  finally
    L.Free();
  end;
end;

var
  K: TKeep;
  I: Int64;
  T: Int64;
begin
  K := TKeep.Create();
  K.Low := 5;
  T := 0;
  for I := 1 to 40 do
    T := T + Length(Plain(I mod 9)) + Length(K.Sorted(I mod 7)) + K.Twice(I mod 6) mod 1000;
  WriteLn(T);
  WriteLn(Plain(8));
  WriteLn(K.Sorted(9));
  WriteLn(K.Twice(10), ' ', K.Guarded(9));
  try
    WriteLn(K.Guarded(-1));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  K.Free();
end.
