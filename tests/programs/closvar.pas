program closvar;
{ Calls through a routine value with arguments by reference: a closure, a
  plain routine's address, a method pointer; var and out, a string, an
  integer and a record. }
type
  TPair = record
    A, B: Int;
  end;
  TTextFunc = reference to function(const APath: string; out AText: string): Boolean;
  TBump = procedure(var AN: Int; var AP: TPair);
  TFill = procedure(var AText: string; AK: Int) of object;
  TStore = class
    FLast: string;
    FFunc: TTextFunc;
    procedure Fill(var AText: string; AK: Int);
    function Ask(const APath: string): string;
  end;
procedure Bump(var AN: Int; var AP: TPair);
begin
  AN := AN + 1;
  AP.A := AP.A + AN;
  AP.B := AP.B * 2;
end;
procedure TStore.Fill(var AText: string; AK: Int);
begin
  AText := AText + IntToStr(AK);
  FLast := AText;
end;
function TStore.Ask(const APath: string): string;
var
  T: string;
begin
  T := 'before';
  if FFunc(APath, T) then
    Result := T
  else
    Result := 'none:' + T;
end;
function Reader(const APrefix: string): TTextFunc;
begin
  Result := function(const APath: string; out AText: string): Boolean
    begin
      AText := APrefix + APath;
      Result := Length(APath) > 1;
    end;
end;
function Use(ATextOf: TTextFunc; const APath: string): string;
var
  Text: string;
begin
  Text := 'old';
  if ATextOf(APath, Text) then
    Result := 'yes ' + Text
  else
    Result := 'no ' + Text;
end;
var
  GT: string;
  GN: Int;
  GP: TPair;
procedure Main();
var
  F: TTextFunc;
  B: TBump;
  M: TFill;
  S: TStore;
  N: Int;
  P: TPair;
  T: string;
begin
  F := Reader('file:');
  WriteLn(Use(F, 'abc'));
  WriteLn(Use(F, 'x'));
  T := 'global';
  if F('direct', T) then
    WriteLn(T);
  B := @Bump;
  N := 1;
  P.A := 10;
  P.B := 3;
  B(N, P);
  B(N, P);
  WriteLn(N, ' ', P.A, ' ', P.B);
  S := TStore.Create();
  M := @S.Fill;
  T := 'm';
  M(T, 7);
  M(T, 8);
  WriteLn(T, ' ', S.FLast);
  S.FFunc := F;
  WriteLn(S.Ask('path'));
  WriteLn(S.Ask('p'));
  { module-level variables by reference }
  GT := 'g';
  if F('global', GT) then
    WriteLn(GT);
  GN := 5;
  GP.A := 1;
  GP.B := 1;
  B(GN, GP);
  WriteLn(GN, ' ', GP.A, ' ', GP.B);
  S.FFunc := nil;
  F := nil;
  S.Free();
end;
begin
  Main();
end.
