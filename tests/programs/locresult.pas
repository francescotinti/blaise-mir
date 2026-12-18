program locresult;
{ A procedure with a local it calls Result: an ordinary variable there. }
type
  TThing = class
    FName: string;
    constructor Create(const AName: string);
    destructor Destroy(); override;
  end;
constructor TThing.Create(const AName: string);
begin
  FName := AName;
end;
destructor TThing.Destroy();
begin
  WriteLn('gone ', FName);
  inherited Destroy();
end;
function Root(const ADir: string): string;
begin
  Result := ADir + '/root';
end;
procedure Check(const ADir: string);
var
  Result: string;
  N: Int;
begin
  Result := Root(ADir);
  WriteLn(Result);
  Result := Result + '!';
  N := Length(Result);
  WriteLn(Result, ' ', N);
end;
procedure Numbers();
var
  Result: Int;
begin
  Result := 4;
  Result := Result * Result;
  WriteLn(Result);
end;
procedure Objects();
var
  Result: TThing;
begin
  Result := TThing.Create('one');
  WriteLn(Result.FName);
  Result := TThing.Create('two');
  WriteLn(Result.FName);
end;
begin
  Check('tmp');
  Numbers();
  Objects();
  WriteLn('end');
end.
