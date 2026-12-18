program weakloc;
{ [Weak] object variables of a routine: written by the runtime, read as
  they are, cleared when the object goes and forgotten when the routine
  leaves, also when an exception takes it out. }
uses SysUtils;
type
  TWin = class
    FName: string;
    constructor Create(const AName: string);
    destructor Destroy(); override;
    function Name(): string;
  end;
constructor TWin.Create(const AName: string);
begin
  FName := AName;
end;
destructor TWin.Destroy();
begin
  WriteLn('gone ', FName);
  inherited Destroy();
end;
function TWin.Name(): string;
begin
  Result := FName;
end;
function Pick(AWin: TWin): TWin;
begin
  Result := AWin;
end;
procedure Show(AWin: TWin);
begin
  if AWin = nil then
    WriteLn('nil')
  else
    WriteLn('win ', AWin.Name());
end;
procedure Test();
var
  A, B: TWin;
  [Weak] W: TWin;
  [Weak] V: TWin;
begin
  A := TWin.Create('a');
  B := TWin.Create('b');
  W := A;
  V := Pick(B);
  Show(W);
  Show(V);
  WriteLn(W.Name(), ' ', V.FName);
  A := nil;
  Show(W);
  if W = nil then
    WriteLn('cleared');
  W := B;
  V := W;
  V := nil;
  Show(V);
  B := nil;
  Show(W);
  A := TWin.Create('c');
  W := A;
  WriteLn(Assigned(W));
end;
procedure Thrower(AWin: TWin);
var
  [Weak] W: TWin;
begin
  W := AWin;
  if W <> nil then
    raise Exception.Create('thrown with ' + W.FName);
  WriteLn('not reached');
end;
procedure Catcher();
var
  A: TWin;
begin
  A := TWin.Create('d');
  try
    Thrower(A);
  except
    on E: Exception do
      WriteLn(E.Message);
  end;
  { the frame that held the weak word is gone: freeing the object must not
    write there }
  A := nil;
  Show(nil);
end;
begin
  Test();
  Catcher();
  WriteLn('end');
end.
