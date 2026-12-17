program intfpin;
uses SysUtils;
type
  IReader = interface
    function Echo(const S: string): Int64;
    function Val(S: string): Int64;
    procedure Split(const S: string; out A: Int64);
    procedure Two(S: string; var A: Int64);
  end;
  TReader = class(IReader)
    function Echo(const S: string): Int64;
    function Val(S: string): Int64;
    procedure Split(const S: string; out A: Int64);
    procedure Two(S: string; var A: Int64);
  end;
function TReader.Echo(const S: string): Int64;
begin
  Result := Length(S);
end;
function TReader.Val(S: string): Int64;
begin
  Result := Length(S) + 1;
end;
procedure TReader.Split(const S: string; out A: Int64);
begin
  A := Length(S);
end;
procedure TReader.Two(S: string; var A: Int64);
begin
  A := A + Length(S);
end;
function UseA(R: IReader; L: string): Int64;
begin
  Result := R.Echo(L);
end;
function UseB(R: IReader; L: string): Int64;
begin
  Result := R.Val(L);
end;
function UseC(R: IReader; L: string): Int64;
begin
  R.Split(L, Result);
end;
function UseD(R: IReader; L: string): Int64;
begin
  Result := 1;
  R.Two(L, Result);
end;
var
  R: IReader;
begin
  R := TReader.Create();
  WriteLn(UseA(R, 'abc'), UseB(R, 'abc'), UseC(R, 'abc'), UseD(R, 'abc'));
end.
