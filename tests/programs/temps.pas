program Temps;

{ When a temporary object dies: a call's result used as a receiver, as an
  argument, in a condition.  The destructor prints, so the moment shows. }

uses
  SysUtils;

type
  TT = class
  public
    FN: Int;
    FLabel: string;
    constructor Create(AN: Int);
    destructor Destroy; override;
    function Me: TT;
    function N: Int;
    function Plus(AOther: TT): Int;
    procedure Show;
  end;

procedure Note(N: Int);
begin
  WriteLn('  note ', N);
end;

constructor TT.Create(AN: Int);
begin
  FN := AN;
end;

destructor TT.Destroy;
begin
  WriteLn('  destroy ', FN);
end;

function TT.Me: TT;
begin
  Result := Self;
end;

function TT.N: Int;
begin
  Note(FN);
  Result := FN;
end;

function TT.Plus(AOther: TT): Int;
begin
  Result := FN + AOther.FN;
end;

procedure TT.Show;
begin
  Note(FN * 100);
end;

function Mk(N: Int): TT;
begin
  Result := TT.Create(N);
  Result.FLabel := 'label ' + IntToStr(N);
end;

function Val(T: TT): Int;
begin
  Result := T.FN;
end;

{ Through the IR. }

function FieldOfResult: Int;
begin
  Result := Mk(1).FN;
  Note(-1);
end;

function TwoReceivers: Int;
begin
  Result := Mk(1).N() + Mk(2).N();
  Note(-2);
end;

function Chain: Int;
begin
  Result := Mk(3).Me().Me().N();
  Note(-3);
end;

function InCondition(L: Int): Int;
begin
  if Mk(4).N() > L then
    Note(-4)
  else
    Note(-40);
  Result := 0;
end;

function InLoop: Int;
begin
  while Mk(5).N() + Result < 7 do
  begin
    Note(-5);
    Inc(Result);
  end;
  Note(-50);
end;

function ArgAndReceiver: Int;
begin
  Result := Mk(6).Plus(Mk(7)) + Val(Mk(8));
  Note(-6);
end;

procedure Statement;
begin
  Mk(9).Show();
  Note(-9);
  Mk(10).Me();
  Note(-10);
  Mk(11);
  Note(-11);
end;

function ShortCircuit(A: Boolean): Boolean;
begin
  Result := A and (Mk(12).N() > 0);
  Note(-12);
end;

function InFor: Int;
var
  I: Int;
begin
  for I := Mk(13).N() to Mk(14).N() do
    Result := Result + I;
  Note(-13);
end;

function Nested: Int;
begin
  Result := Val(Mk(17).Me()) + Mk(18).Me().FN;
  Note(-17);
end;

procedure FieldStore(T: TT);
begin
  T.FN := Mk(19).N() + 1;
  Note(-19);
  Mk(20).FN := 3;
  Note(-20);
end;

{ The field outlives the temporary it is read from. }
function LabelOfTemporary(N: Int): string;
begin
  Result := Mk(N).FLabel;
  Note(-24);
end;

function LabelLength(N: Int): Int;
var
  S: string;
begin
  S := Mk(N).Me().FLabel;
  Result := Length(S) + Length(Mk(N + 1).FLabel);
  if Mk(N).FLabel = S then
    Result := Result + 100;
end;

function Early(K: Int): Int;
begin
  if Mk(21).N() = K then
    Exit(Mk(22).N());
  Result := Mk(23).N();
end;

var
  T: TT;

begin
  WriteLn(FieldOfResult());
  WriteLn(TwoReceivers());
  WriteLn(Chain());
  WriteLn(InCondition(0));
  WriteLn(InCondition(9));
  WriteLn(InLoop());
  WriteLn(ArgAndReceiver());
  Statement();
  WriteLn(ShortCircuit(True));
  WriteLn(ShortCircuit(False));
  WriteLn(InFor());
  WriteLn(Nested());
  T := Mk(99);
  FieldStore(T);
  WriteLn(T.FN);
  WriteLn(LabelOfTemporary(24), '|', LabelOfTemporary(1000), '|');
  WriteLn(LabelLength(25), ' ', LabelLength(99));
  WriteLn(Early(21));
  WriteLn(Early(0));
end.
