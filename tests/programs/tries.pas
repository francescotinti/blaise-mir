program Tries;

{ try/finally and try/except through the IR.  Destructors print, so the
  moment a temporary or an exception object dies shows. }

uses
  SysUtils;

type
  ESmall = class(Exception)
  end;

  EBig = class(Exception)
  public
    destructor Destroy; override;
  end;

  TT = class
  public
    FN: Int;
    constructor Create(AN: Int);
    destructor Destroy; override;
    function Check(ALimit: Int): Int;
    function Twice: Int;
  end;

procedure Note(const S: string; N: Int);
begin
  WriteLn('  ', S, ' ', N);
end;

destructor EBig.Destroy;
begin
  WriteLn('  big gone');
end;

constructor TT.Create(AN: Int);
begin
  FN := AN;
  if AN < 0 then
    raise ESmall.Create('negative');
end;

destructor TT.Destroy;
begin
  WriteLn('  destroy ', FN);
end;

function TT.Check(ALimit: Int): Int;
begin
  if FN > ALimit then
    raise EBig.Create('over ' + IntToStr(ALimit));
  Result := FN;
end;

function TT.Twice: Int;
begin
  Result := FN * 2;
end;

procedure Work(N: Int);
begin
  if N > 3 then
    raise EBig.Create('big ' + IntToStr(N));
  if N < 0 then
    raise ESmall.Create('small ' + IntToStr(N));
  Note('work', N);
end;

{ Through the IR. }

function Finally1(N: Int): Int;
begin
  Result := 1;
  try
    Work(N);
    Result := 2;
  finally
    Note('finally', Result);
  end;
  Result := Result + 10;
end;

function ExitInTry(N: Int): Int;
var
  S: string;
begin
  S := IntToStr(N);
  try
    if N = 1 then
      Exit(10);
    Work(N);
  finally
    Note('len', Length(S));
    S := '';
  end;
  Result := 4;
end;

function Loops(N: Int): Int;
var
  I: Int;
begin
  for I := 0 to N do
  begin
    try
      if I = 1 then
        Continue;
      if I = 3 then
        Break;
      Result := Result + 1;
    finally
      Note('iter', I);
    end;
    Result := Result + 100;
  end;
end;

function Nested(N: Int): Int;
begin
  try
    try
      Work(N);
      if N = 2 then
        Exit(-2);
      Result := 1;
    finally
      Note('inner', N);
    end;
    Result := Result + 1;
  finally
    Note('outer', N);
  end;
end;

function Catch(N: Int): string;
begin
  try
    Work(N);
    Result := 'ok';
  except
    on E: ESmall do
      Result := 'small: ' + E.Message;
    on E: EBig do
      Result := 'big: ' + E.Message;
  end;
end;

function CatchSmall(N: Int): string;
begin
  try
    Work(N);
    Result := 'ok';
  except
    on E: ESmall do
      Result := E.Message;
  end;
end;

function CatchAll(N: Int): Int;
begin
  try
    Work(N);
    Result := 0;
  except
    Result := 7;
    Note('caught', N);
  end;
end;

function CatchElse(N: Int): Int;
begin
  try
    Work(N);
    Result := 0;
  except
    on ESmall do
      Result := 1;
  else
    Result := 2;
  end;
end;

procedure Again(N: Int);
begin
  try
    Work(N);
  except
    on E: EBig do
    begin
      Note('again', N);
      raise;
    end;
  end;
end;

function Translate(N: Int): Int;
begin
  try
    Work(N);
    Result := 0;
  except
    on E: EBig do
      raise ESmall.Create('was ' + E.Message);
  end;
end;

function ExitInHandler(N: Int): Int;
begin
  Result := 1;
  try
    Work(N);
  except
    on E: Exception do
    begin
      Note('leaving', Length(E.Message));
      Exit(-1);
    end;
  end;
  Result := 2;
end;

function TempAcrossRaise(N: Int): Int;
begin
  try
    Result := TT.Create(N).Check(5) + TT.Create(1).Twice();
  except
    on E: EBig do
    begin
      Note('temp', N);
      Result := -N;
    end;
  end;
end;

function ConstructorRaises(N: Int): Int;
var
  T: TT;
begin
  try
    T := TT.Create(N);
    Result := T.Twice();
  except
    on E: ESmall do
      Result := -100;
  end;
  Note('constructed', Result);
end;

function InLoop(N: Int): Int;
var
  I: Int;
begin
  for I := 0 to N do
    try
      Work(I);
      Result := Result + 1;
    except
      on E: EBig do
      begin
        Result := Result + 1000;
        if I > 4 then
          Break;
      end;
    end;
end;

function FinallyInFinally(N: Int): Int;
begin
  try
    Result := 1;
  finally
    try
      Work(N);
    finally
      Note('deep', N);
    end;
  end;
end;

function HandlerRaises(N: Int): Int;
begin
  try
    try
      Work(N);
      Result := 0;
    except
      on E: EBig do
      begin
        Work(-1);
        Result := 5;
      end;
    end;
  except
    on E: ESmall do
      Result := 9;
  end;
end;

procedure Report(const AWhat: string; N: Int);
begin
  WriteLn(AWhat, ' ', N);
end;

var
  I: Int;

begin
  Report('finally', Finally1(1));
  try
    Report('finally', Finally1(9));
  except
    on E: Exception do
      WriteLn('main caught ', E.Message);
  end;
  Report('exit', ExitInTry(1));
  Report('exit', ExitInTry(2));
  Report('loops', Loops(5));
  Report('nested', Nested(1));
  Report('nested', Nested(2));
  try
    Report('nested', Nested(8));
  except
    on E: Exception do
      WriteLn('main caught ', E.Message);
  end;
  WriteLn(Catch(1), ' | ', Catch(8), ' | ', Catch(-4));
  WriteLn(CatchSmall(-1));
  try
    WriteLn(CatchSmall(6));
  except
    on E: Exception do
      WriteLn('main caught ', E.Message);
  end;
  Report('all', CatchAll(2));
  Report('all', CatchAll(20));
  Report('else', CatchElse(1) * 100 + CatchElse(-1) * 10 + CatchElse(9));
  try
    Again(2);
    Again(7);
  except
    on E: Exception do
      WriteLn('main caught ', E.Message);
  end;
  try
    Report('translate', Translate(3));
    Report('translate', Translate(30));
  except
    on E: Exception do
      WriteLn('main caught ', E.Message);
  end;
  Report('handler exit', ExitInHandler(2) * 10 + ExitInHandler(5));
  Report('temp', TempAcrossRaise(3));
  Report('temp', TempAcrossRaise(8));
  Report('ctor', ConstructorRaises(4));
  Report('ctor', ConstructorRaises(-4));
  Report('in loop', InLoop(7));
  Report('deep', FinallyInFinally(1));
  try
    Report('deep', FinallyInFinally(11));
  except
    on E: Exception do
      WriteLn('main caught ', E.Message);
  end;
  Report('handler raises', HandlerRaises(1) + HandlerRaises(12));
  for I := 1 to 3 do
    Report('again', CatchAll(I * 3));
  WriteLn('end');
end.
