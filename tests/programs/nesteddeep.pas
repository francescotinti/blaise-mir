program nesteddeep;
type
  TPlain = procedure;
procedure Hello();
begin
  WriteLn('hello');
end;
procedure LocalTypes();
type
  TP2 = procedure;
  TNum = Int64;
var
  P: TP2;
  N: TNum;
begin
  P := @Hello;
  N := 4;
  if Pointer(P) = Pointer(@Hello) then
    WriteLn('same');
  P();
  WriteLn(N);
end;
procedure Outer(N: Int32);
var
  Buf: string;
  Count: Int64;
  procedure Has(const AName: string; const ABytes: array of Int32);
  var
    I: Int64;
    Sum: Int64;
  begin
    Sum := 0;
    for I := 0 to High(ABytes) do
      Sum := Sum + ABytes[I];
    Buf := Buf + AName + IntToStr(Sum) + ';';
    Count := Count + Length(ABytes);
  end;
begin
  Buf := '';
  Count := 0;
  Has('a', [1, 2, 3]);
  Has('b', [5, 10]);
  WriteLn(Buf, ' ', Count);
end;
type
  TT = class
    FLog: string;
    procedure Note(const S: string);
    procedure Run();
  end;
procedure TT.Note(const S: string);
begin
  FLog := FLog + S;
end;
procedure TT.Run();
  procedure Has(const AName: string; const ABytes: array of Int32);
  var
    Want: string;
    I: Int64;
  begin
    Want := '';
    for I := 0 to High(ABytes) do
      Want := Want + IntToStr(ABytes[I]);
    Note(AName + ':' + Want + ' ');
  end;
begin
  Has('r', [72, 15]);
  Has('s', [0]);
  WriteLn(FLog);
end;
procedure with_t();
var
  T: TT;
begin
  T := TT.Create();
  T.Run();
  T.Free();
end;
procedure Deep(const ATarget: string);
var
  Names: array of string;
  Hit: string;
  procedure Check(const APre: string);
  var
    K: Int64;
    function ParentOf(const ASym: string): string;
    var
      I: Int64;
    begin
      for I := 0 to Length(Names) - 1 do
        if Names[I] = ASym then
        begin
          Hit := APre + Names[I];
          K := K + 1;
          Exit(Hit);
        end;
      Result := '?';
    end;
  begin
    K := 0;
    WriteLn(ParentOf(ATarget), ' ', ParentOf('zz'), ' ', K);
  end;
begin
  SetLength(Names, 2);
  Names[0] := 'x' + ATarget;
  Names[1] := ATarget;
  Check('p:');
  Check('q:');
  WriteLn(Hit);
end;
begin
  LocalTypes();
  Outer(5);
  with_t();
  Deep('t1');
end.
