program intfrec;
{ Records returned by calls through an interface: one that comes through a
  buffer, one in a float register, one in two integer registers; into a
  variable, a field, a result.  The third call's arguments read the record
  being assigned, which upstream has already emptied. }
uses
  SysUtils;
type
  TResult = record
    Code: Int;
    Output: string;
    Extra: Int;
  end;
  TPointF = record
    X, Y: Float32;
  end;
  TPair = record
    A, B: Int;
  end;
  ITool = interface
    function Run(const ACmd: string; N: Int): TResult;
    function Origin(): TPointF;
    function Scaled(F: Float32): TPointF;
    function Pair(N: Int): TPair;
  end;
  TTool = class(TObject, ITool)
    FRuns: Int;
    function Run(const ACmd: string; N: Int): TResult;
    function Origin(): TPointF;
    function Scaled(F: Float32): TPointF;
    function Pair(N: Int): TPair;
  end;
  TUser = class
    FTool: ITool;
    FLast: TResult;
    procedure Go(const ACmd: string);
    function Where(): TPointF;
  end;
function TTool.Run(const ACmd: string; N: Int): TResult;
begin
  FRuns := FRuns + 1;
  Result.Code := N + FRuns;
  Result.Output := ACmd + '#' + IntToStr(FRuns);
  Result.Extra := 7;
end;
function TTool.Origin(): TPointF;
begin
  Result.X := 1.5;
  Result.Y := 2.5;
end;
function TTool.Scaled(F: Float32): TPointF;
begin
  Result.X := 1.5 * F;
  Result.Y := 2.5 * F;
end;
function TTool.Pair(N: Int): TPair;
begin
  Result.A := N;
  Result.B := N * 2;
end;
procedure TUser.Go(const ACmd: string);
var
  R: TResult;
begin
  R := FTool.Run(ACmd, 10);
  WriteLn(R.Code, ' ', R.Output, ' ', R.Extra);
  FLast := FTool.Run(ACmd + '!', 20);
  WriteLn(FLast.Code, ' ', FLast.Output);
  R := FTool.Run(R.Output, R.Code);
  WriteLn(R.Code, ' ', R.Output);
end;
function TUser.Where(): TPointF;
var
  P: TPointF;
  Q: TPair;
begin
  P := FTool.Origin();
  WriteLn(Trunc(P.X * 100), ' ', Trunc(P.Y * 100));
  P := FTool.Scaled(2.0);
  WriteLn(Trunc(P.X * 100), ' ', Trunc(P.Y * 100));
  Q := FTool.Pair(21);
  WriteLn(Q.A, ' ', Q.B);
  Result := FTool.Scaled(P.X);
end;
var
  U: TUser;
  T: ITool;
  P: TPointF;
  R: TResult;
begin
  U := TUser.Create();
  U.FTool := TTool.Create();
  U.Go('build');
  P := U.Where();
  WriteLn(Trunc(P.X * 100), ' ', Trunc(P.Y * 100));
  T := U.FTool;
  R := T.Run('main', 1);
  WriteLn(R.Code, ' ', R.Output);
  T := nil;
  U.Free();
end.
