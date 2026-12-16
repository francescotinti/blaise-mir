program nested;
{ Routines declared inside routines: the inner ones read and write the
  variables of the outer one, which passes them the addresses. }

uses
  SysUtils, Classes;

type
  TTally = class
  private
    FBase: Int64;
  public
    function Sum(AUpTo: Int64): Int64;
    function Names(ACount: Int64): string;
  end;

function Count(const S: string; ACh: Byte): Int64;
var
  N: Int64;

  procedure Note(AIndex: Int64);
  begin
    if S[AIndex] = ACh then
      N := N + 1;
  end;

var
  I: Int64;
begin
  N := 0;
  for I := 0 to Length(S) - 1 do
    Note(I);
  Result := N;
end;

function Build(ACount: Int64): string;
var
  Acc: string;
  Sep: string;

  procedure Add(const APart: string);
  begin
    if Acc <> '' then
      Acc := Acc + Sep;
    Acc := Acc + APart;
  end;

  function Size(): Int64;
  begin
    Result := Length(Acc);
  end;

var
  I: Int64;
begin
  Acc := '';
  Sep := ', ';
  for I := 1 to ACount do
    Add('p' + IntToStr(I));
  Result := Acc + ' (' + IntToStr(Size()) + ')';
end;

function Deep(AStart: Int64): Int64;
var
  Total: Int64;

  procedure Outer(ABy: Int64);

    procedure Inner(ATimes: Int64);
    begin
      Total := Total + ABy * ATimes;
    end;

  begin
    Inner(2);
    Inner(3);
  end;

begin
  Total := AStart;
  Outer(1);
  Outer(10);
  Result := Total;
end;

function TTally.Sum(AUpTo: Int64): Int64;
var
  Acc: Int64;

  procedure Step(AValue: Int64);
  begin
    Acc := Acc + AValue;
  end;

var
  I: Int64;
begin
  Acc := FBase;
  for I := 1 to AUpTo do
    Step(I);
  Result := Acc;
end;

function TTally.Names(ACount: Int64): string;
var
  L: TStringList;

  procedure Put(AIndex: Int64);
  begin
    L.Add('n' + IntToStr(AIndex));
  end;

var
  I: Int64;
begin
  L := TStringList.Create();
  for I := 1 to ACount do
    Put(I);
  Result := L.CommaText;
  L.Free();
end;

function Guarded(ALimit: Int64): Int64;
var
  Seen: Int64;

  procedure Check(AValue: Int64);
  begin
    if AValue > ALimit then
      raise Exception.Create('too big');
    Seen := Seen + 1;
  end;

begin
  Seen := 0;
  try
    Check(1);
    Check(2);
    Check(99);
    Check(3);
  except
    on E: Exception do
      Seen := Seen + 100;
  end;
  Result := Seen;
end;

var
  T: TTally;
begin
  WriteLn(Count('banana', 97));
  WriteLn(Build(3));
  WriteLn(Deep(5));
  T := TTally.Create();
  WriteLn(T.Sum(4), ' ', T.Names(3));
  T.Free();
  WriteLn(Guarded(10));
end.
