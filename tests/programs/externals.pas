program externals;
{ Calls to routines bound by name to code written elsewhere: the runtime's
  own, which the standard library declares external. }

uses
  SysUtils, Classes;

function BlaiseGetMem(ASize: Int64): Pointer; external name '_BlaiseGetMem';
procedure BlaiseFreeMem(APtr: Pointer); external name '_BlaiseFreeMem';

procedure Fill(P: PChar; ACount: Int64; AByte: Byte);
var
  I: Int64;
begin
  for I := 0 to ACount - 1 do
    P[I] := AByte + I;
end;

function Sum(P: PChar; ACount: Int64): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to ACount - 1 do
    Result := Result + P[I];
end;

procedure Blocks();
var
  P: Pointer;
begin
  P := BlaiseGetMem(64);
  Fill(PChar(P), 16, 10);
  WriteLn(Sum(PChar(P), 16));
  BlaiseFreeMem(P);
end;

procedure Conversions();
var
  N: Int64;
  V: Int32;
begin
  if TryStrToInt64('12345', N) then
    WriteLn('int64 ', N);
  if TryStrToInt('-77', V) then
    WriteLn('int ', V);
  if not TryStrToInt('7x', V) then
    WriteLn('not a number');
  WriteLn(GetEnvironmentVariable('BLAISE_MIR_NO_SUCH_VARIABLE') = '');
end;

begin
  Blocks();
  Conversions();
end.
