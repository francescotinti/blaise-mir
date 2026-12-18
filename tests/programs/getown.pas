program getown;
{ A property read on an object a call handed over: the object is given
  back as soon as the getter has returned; a method's receiver lasts the
  statement. }
type
  TThing = class
    FName: string;
    constructor Create(const AName: string);
    destructor Destroy; override;
    function GetTitle: string;
    function GetSize: Int;
    function GetSelf: TThing;
    function Title2: string;
    property Title: string read GetTitle;
    property Size: Int read GetSize;
    function GetItem(AIndex: Int): string;
    function GetPart(AIndex: Int): TThing;
    property Me: TThing read GetSelf;
    property Items[AIndex: Int]: string read GetItem; default;
    property Parts[AIndex: Int]: TThing read GetPart;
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
function TThing.GetTitle: string;
begin
  Result := 'title ' + FName;
end;
function TThing.Title2: string;
begin
  Result := 'title2 ' + FName;
end;
function TThing.GetSize: Int;
begin
  Result := Length(FName);
end;
function TThing.GetItem(AIndex: Int): string;
begin
  Result := FName + IntToStr(AIndex);
end;
function TThing.GetPart(AIndex: Int): TThing;
begin
  Result := TThing.Create(FName + '.' + IntToStr(AIndex));
end;
function TThing.GetSelf: TThing;
begin
  Result := Self;
end;
function Make(const AName: string): TThing;
begin
  Result := TThing.Create(AName);
end;
procedure Say(const A: string; B: Int); overload;
begin
  WriteLn('say ', A, ' ', B);
end;
procedure Say(const A: string; B: Boolean); overload;
begin
  WriteLn('say ', A, ' ', B);
end;
procedure Run;
var
  S: string;
  N: Int;
begin
  WriteLn(Make('a').Title);
  WriteLn(Make('b').Size);
  S := Make('c').Title;
  WriteLn(S);
  N := Make('dd').Size + Make('eee').Size;
  WriteLn(N);
  Say(Make('f').Title, Make('gg').Size);
  WriteLn(Make('h').Title2());
  if Make('i').Size > 0 then
    WriteLn('positive');
  WriteLn(Make('j').Me.Title);
  WriteLn(Make('k').Me.Size);
  WriteLn(Make('l').Items[3]);
  WriteLn(Make('m')[4]);
  WriteLn(Make('n').Parts[1].Title);
  WriteLn(Make('o').Parts[2].Parts[3].Size);
  S := Make('p').Parts[1].Title2();
  WriteLn(S);
  Say(Make('q').Parts[1].Title + '!', Make('r').Parts[2].Items[5] = 'x');
  while Make('s').Size > 5 do
    WriteLn('never');
  for N := 1 to Make('tt').Size do
    WriteLn('turn ', N);
end;
begin
  Run();
end.
