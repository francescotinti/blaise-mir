program Ctor;

{ Constructor calls, Free and raise.  The destructor prints, so that the
  moment every object dies shows. }

uses
  SysUtils;

type
  ETooBig = class(Exception)
  end;

  TPlain = class
  public
    FN: Int;
  end;

  TT = class
  public
    FN: Int;
    FChild: TT;
    FPlain: TPlain;
    constructor Create(AN: Int);
    destructor Destroy; override;
    function N: Int; virtual;
    procedure Adopt(AChild: TT);
    procedure DropChild;
    procedure Renew(AN: Int);
  end;

  TSub = class(TT)
  public
    constructor Create(AN: Int);
    function N: Int; override;
  end;

  TDefault = class(TT)
  end;

procedure Note(const S: string; N: Int);
begin
  WriteLn('  ', S, ' ', N);
end;

constructor TT.Create(AN: Int);
begin
  FN := AN;
  if AN > 100 then
    raise ETooBig.Create('too big');
end;

destructor TT.Destroy;
begin
  Note('destroy', FN);
  inherited Destroy();
end;

function TT.N: Int;
begin
  Result := FN;
end;

procedure TT.Adopt(AChild: TT);
begin
  FChild := AChild;
end;

procedure TT.DropChild;
begin
  FChild.Free();
  FPlain.Free();
end;

procedure TT.Renew(AN: Int);
begin
  FChild := TT.Create(AN);
  FPlain := TPlain.Create();
  FPlain.FN := AN;
end;

constructor TSub.Create(AN: Int);
begin
  inherited Create(AN * 2);
end;

function TSub.N: Int;
begin
  Result := FN + 1;
end;

{ Through the IR. }

function Make(AN: Int): TT;
begin
  Result := TT.Create(AN);
end;

function MakeSub(AN: Int): TT;
begin
  Result := TSub.Create(AN);
end;

function MakeDefault(AN: Int): TT;
begin
  Result := TDefault.Create(AN);
end;

function MakePlain: TPlain;
begin
  Result := TPlain.Create();
  Result.FN := 5;
end;

function Take(T: TT): Int;
begin
  Result := T.N();
end;

function Temporaries: Int;
begin
  Result := Take(TT.Create(1)) + TSub.Create(2).N();
  Note('after', Result);
end;

procedure Discarded;
var
  T: TT;
begin
  T := TT.Create(3);
  T := TT.Create(4);
  Note('replaced', T.N());
  T.Free();
  Note('freed', 0);
  T := TT.Create(5);
  T.Adopt(TT.Create(6));
end;

procedure Check(AN: Int);
begin
  if AN > 10 then
    raise ETooBig.Create('check failed');
  Note('checked', AN);
end;

procedure Rethrow(E: Exception);
begin
  raise E;
end;

function Guarded(AN: Int): TT;
var
  Keep: TT;
begin
  Keep := TT.Create(7);
  Result := TT.Create(AN);
  Note('made', Keep.N());
end;

procedure Fields(T: TT);
begin
  T.Renew(8);
  Note('renewed', T.FChild.N() + T.FPlain.FN);
  T.DropChild();
  Note('dropped', 0);
  T.DropChild();
  T.Renew(9);
  T.Renew(10);
end;

var
  T: TT;
  E: Exception;

begin
  T := Make(20);
  WriteLn(T.N(), ' ', Take(MakeSub(21)), ' ', MakeDefault(22).N(), ' ', MakePlain().FN);
  WriteLn(Temporaries());
  Discarded();
  WriteLn('guarded');
  try
    Guarded(200);
  except
    on X: ETooBig do
      WriteLn('caught ', X.Message);
  end;
  try
    Check(3);
    Check(30);
  except
    on X: Exception do
      WriteLn('caught ', X.Message);
  end;
  E := Exception.Create('kept');
  try
    Rethrow(E);
  except
    on X: Exception do
      WriteLn('caught ', X.Message, ' ', X = E);
  end;
  WriteLn(E.Message);
  Fields(T);
  WriteLn('end');
end.
