program closurerec;
uses SysUtils;
type
  TProc = reference to procedure;
  TRnd = record
    A, B: Int64;
    function Next(N: Int64): Int64;
  end;
  ERnd = class(Exception) end;
function TRnd.Next(N: Int64): Int64;
begin
  if N <= 0 then
    raise ERnd.Create('bad ' + IntToStr(N));
  A := A * 3 + B;
  Result := A mod N;
end;
procedure Expect(const AName: string; P: TProc);
begin
  try
    P();
    WriteLn(AName, ' ok');
  except
    on E: Exception do
      WriteLn(AName, ' raised ', E.Message);
  end;
end;
procedure RecCap();
var
  R: TRnd;
begin
  R.A := 5;
  R.B := 7;
  Expect('next0', procedure begin R.Next(0); end);
  Expect('next9', procedure begin R.Next(9); end);
  Expect('none', procedure begin WriteLn('plain'); end);
  WriteLn(R.A, ' ', R.Next(100));
end;
procedure BlockCap();
var
  Bad: array[0..2] of string;
  I: Int64;
begin
  Bad[0] := 'x' + IntToStr(1);
  Bad[1] := 'y' + IntToStr(2);
  Bad[2] := 'z' + IntToStr(3);
  for I := 0 to 2 do
  begin
    var Path: string := Bad[I];
    Expect('#' + IntToStr(I),
      procedure
      begin
        if Length(Path) > 1 then
          raise ERnd.Create(Path);
      end);
  end;
end;
begin
  RecCap();
  BlockCap();
end.
