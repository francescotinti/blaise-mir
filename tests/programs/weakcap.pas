program weakcap;
{ A [Weak] object variable that a closure shares with its routine: a word
  of the environment the runtime knows of, cleared by the environment's
  cleanup. }
type
  TProc = reference to procedure();
  TWin = class
    FName: string;
    FOnClick: TProc;
    constructor Create(const AName: string);
    destructor Destroy(); override;
    procedure Click();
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
procedure TWin.Click();
begin
  if FOnClick <> nil then
    FOnClick();
end;
function NewWin(const AName: string): TWin;
var
  [Weak] W: TWin;
  N: Int;
begin
  Result := TWin.Create(AName);
  W := Result;
  N := 0;
  Result.FOnClick := procedure ()
    begin
      Inc(N);
      if W = nil then
        WriteLn('no window')
      else
        WriteLn('click ', N, ' on ', W.FName);
    end;
end;
function Watcher(AWin: TWin): TProc;
var
  [Weak] W: TWin;
begin
  W := AWin;
  Result := procedure ()
    begin
      if W <> nil then
        WriteLn('alive ', W.FName)
      else
        WriteLn('dead');
    end;
  W := nil;
  W := AWin;
end;
var
  A, B: TWin;
  P: TProc;
begin
  A := NewWin('a');
  A.Click();
  A.Click();
  B := TWin.Create('b');
  P := Watcher(B);
  P();
  B.Free();
  B := nil;
  P();
  P := nil;
  A.Free();
  WriteLn('end');
end.
