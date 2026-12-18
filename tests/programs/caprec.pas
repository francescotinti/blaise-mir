program caprec;
{ Closures that share with their routine a record with counted fields and
  an interface, a local and a parameter; calls through the shared
  interface, which is given nil by the closure itself. }
uses
  SysUtils;
type
  TResult = record
    Code: Int;
    Output: string;
    Lines: array of string;
  end;
  TDone = reference to procedure(const R: TResult);
  TJob = reference to procedure;
  IProc = interface
    function Name(): string;
    procedure Kill();
  end;
  TProc = class(TObject, IProc)
    FName: string;
    constructor Create(const AName: string);
    destructor Destroy(); override;
    function Name(): string;
    procedure Kill();
  end;
constructor TProc.Create(const AName: string);
begin
  FName := AName;
end;
destructor TProc.Destroy();
begin
  WriteLn('gone ', FName);
  inherited Destroy();
end;
function TProc.Name(): string;
begin
  Result := FName;
end;
procedure TProc.Kill();
begin
  WriteLn('kill ', FName);
end;
function Run(ADone: TDone; ACode: Int): TJob;
var
  R: TResult;
begin
  R.Code := ACode;
  R.Output := 'out ' + IntToStr(ACode);
  SetLength(R.Lines, 2);
  R.Lines[0] := 'a' + IntToStr(ACode);
  R.Lines[1] := 'b';
  Result := procedure
    begin
      R.Code := R.Code + 1;
      ADone(R);
    end;
  R.Output := R.Output + '!';
end;
function Watch(AProc: IProc): TJob;
var
  P: IProc;
  N: Int;
begin
  P := AProc;
  N := 0;
  Result := procedure
    begin
      N := N + 1;
      if P <> nil then
      begin
        WriteLn(N, ' watching ', P.Name(), ' and ', AProc.Name());
        if N = 2 then
        begin
          P.Kill();
          P := nil;
        end;
      end
      else
        WriteLn(N, ' nothing to watch but ', AProc.Name());
    end;
end;
var
  J: TJob;
  I: IProc;
begin
  J := Run(procedure(const R: TResult) begin WriteLn(R.Code, ' ', R.Output, ' ', Length(R.Lines), ' ', R.Lines[0]); end, 7);
  J();
  J();
  I := TProc.Create('p1');
  J := Watch(I);
  I := nil;
  J();
  J();
  J();
  J := nil;
  WriteLn('end');
end.
