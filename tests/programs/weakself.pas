program weakself;
{ Closures that capture [Weak Self]: the environment holds no reference to
  the object, and Self reads nil once the object is gone, also when it
  goes while the closure runs. }
uses
  SysUtils;
type
  TProc = reference to procedure;
  TFn = reference to function(A: Int): Int;
  TBox = class
    FN: Int;
    FName: string;
    destructor Destroy(); override;
    function Hook(): TProc;
    function Calc(): TFn;
    function Named(const APrefix: string; AStep: Int): TFn;
    function Suicide(): TProc;
    procedure Bump();
    function Describe(): string;
  end;
var
  Keeper: TBox;

destructor TBox.Destroy();
begin
  WriteLn('destroy ', FName);
  inherited Destroy();
end;
procedure TBox.Bump();
begin
  FN := FN + 1;
end;
function TBox.Describe(): string;
begin
  Result := FName + '=' + IntToStr(FN);
end;
function TBox.Hook(): TProc;
begin
  Result := procedure [Weak Self] ()
    begin
      if Self <> nil then Self.Bump();
    end;
end;
function TBox.Calc(): TFn;
begin
  Result := function [Weak Self] (A: Int): Int
    begin
      if Self = nil then Exit(-1);
      Result := Self.FN + A;
    end;
end;
{ a weak Self beside a parameter and a local the closure shares }
function TBox.Named(const APrefix: string; AStep: Int): TFn;
var
  Calls: Int;
begin
  Calls := 0;
  Result := function [Weak Self] (A: Int): Int
    begin
      Calls := Calls + AStep;
      if Self <> nil then
        WriteLn(APrefix, ' ', Self.Describe(), ' ', Calls)
      else
        WriteLn(APrefix, ' gone ', Calls);
      Result := Calls + A;
    end;
end;
{ the object goes while the closure runs: Self is nil afterwards }
function TBox.Suicide(): TProc;
begin
  Result := procedure [Weak Self] ()
    begin
      WriteLn('before ', Self <> nil);
      Keeper := nil;
      WriteLn('after ', Self <> nil);
    end;
end;

var
  B: TBox;
  P, S: TProc;
  F, G: TFn;
begin
  B := TBox.Create();
  B.FName := 'box';
  P := B.Hook();
  F := B.Calc();
  G := B.Named('g', 3);
  P();
  P();
  WriteLn(B.FN, ' ', F(10), ' ', G(1));
  WriteLn(G(2));
  B := nil;
  WriteLn('released');
  P();
  WriteLn(F(10), ' ', G(5));
  Keeper := TBox.Create();
  Keeper.FName := 'keeper';
  S := Keeper.Suicide();
  S();
  S();
end.
