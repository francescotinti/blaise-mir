program nestclos;
{ A closure written inside a closure: it shares the variables of the
  routine around both, and runs with the outer one's environment. }
uses
  SysUtils;
type
  TJob = reference to procedure;
  TPick = reference to function(const S: string): string;
  TBox = class
    FName: string;
    FFirst, FSecond: TJob;
    FCount: Int;
    procedure Register(AJob: TJob);
    procedure Choose(const ATitle: string; APick: TPick);
    procedure Install(const APrefix: string);
    procedure RunAll();
  end;
procedure TBox.Register(AJob: TJob);
begin
  FCount := FCount + 1;
  if FCount = 1 then
    FFirst := AJob
  else
    FSecond := AJob;
end;
procedure TBox.Choose(const ATitle: string; APick: TPick);
begin
  WriteLn(ATitle, ': ', APick('x'), ' ', APick('y'));
end;
procedure TBox.Install(const APrefix: string);
var
  Count: Int;
begin
  Count := 0;
  { a closure in a closure that shares what the outer one shares }
  Register(procedure
    begin
      Count := Count + 1;
      Choose('first', function(const S: string): string
        begin
          Result := APrefix + S + IntToStr(Count) + FName;
        end);
    end);
  { and one with a result, after a statement of its own }
  Register(procedure
    var
      Local: string;
    begin
      Local := 'L' + IntToStr(Count);
      Count := Count + 10;
      WriteLn(Local);
      Choose('second', function(const S: string): string
        begin
          Count := Count + 100;
          Result := S + APrefix + IntToStr(Count);
        end);
    end);
end;
procedure TBox.RunAll();
begin
  FFirst();
  FSecond();
end;
var
  B: TBox;
begin
  B := TBox.Create();
  B.FName := '@box';
  B.Install('p-');
  B.RunAll();
  B.RunAll();
  B.FFirst := nil;
  B.FSecond := nil;
  B.Free();
end.
