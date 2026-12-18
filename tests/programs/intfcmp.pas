program intfcmp;
{ An interface compared with nil or with another, when it is what a call
  returned, a property, a field reached through a call, or Result. }
type
  IThing = interface
    function Name: string;
  end;
  TThing = class(IThing)
    FName: string;
    constructor Create(const AName: string);
    destructor Destroy; override;
    function Name: string;
  end;
  THolder = class
    FThing: IThing;
    FOther: THolder;
    function GetThing: IThing;
    function Other: THolder;
    function Find(const AName: string): IThing;
    function Check: Boolean;
    property Thing: IThing read GetThing;
    property Plain: IThing read FThing;
  end;
constructor TThing.Create(const AName: string);
begin
  FName := AName;
end;
destructor TThing.Destroy;
begin
  WriteLn('gone ', FName);
  inherited Destroy();
end;
function TThing.Name: string;
begin
  Result := FName;
end;
function THolder.GetThing: IThing;
begin
  Result := FThing;
end;
function THolder.Other: THolder;
begin
  Result := FOther;
end;
function THolder.Find(const AName: string): IThing;
begin
  Result := nil;
  if AName = 'none' then
    Exit;
  Result := TThing.Create(AName);
  if Result = nil then
    WriteLn('never');
  if Result <> nil then
    WriteLn('found ', Result.Name());
end;
function THolder.Check: Boolean;
begin
  Result := (FThing <> nil) and (GetThing() <> nil) and (Thing = FThing);
end;
function Make(const AName: string): IThing;
begin
  if AName = '' then
    Exit(nil);
  Result := TThing.Create(AName);
end;
procedure Run;
var
  H: THolder;
  A, B: IThing;
  N: Int;
begin
  H := THolder.Create();
  H.FOther := H;
  if Make('') = nil then
    WriteLn('nil made');
  { (what the condition of an if holds is given back here once the
    condition is known, in upstream's build where the statement ends: the
    body prints nothing, so that the two builds print the same) }
  N := 0;
  if Make('m1') <> nil then
    N := N + 1;
  WriteLn('m1 made ', N);
  WriteLn(Make('m2') <> nil);
  if H.Thing = nil then
    WriteLn('no thing');
  H.FThing := TThing.Create('held');
  if H.Thing <> nil then
    WriteLn('thing');
  if H.Plain <> nil then
    WriteLn('plain');
  if H.Other().Thing <> nil then
    WriteLn('other thing');
  if H.Other().FThing <> nil then
    WriteLn('other field');
  if H.FOther.FThing <> nil then
    WriteLn('field field');
  if H.Find('none') = nil then
    WriteLn('not found');
  if H.Find('x') <> nil then
    WriteLn('found x');
  A := H.FThing;
  B := Make('b');
  WriteLn(A = B, ' ', A = H.FThing, ' ', H.Thing = A, ' ', H.Find('y') = A, ' ', A <> H.Thing);
  WriteLn(H.Check());
  while Make('loop') = nil do
    WriteLn('never');
  A := nil;
  B := nil;
  H.FThing := nil;
  H.FOther := nil;
  H.Free();
end;
begin
  Run();
end.
