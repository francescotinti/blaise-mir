program Arcs;

{ Reference counting of class references and strings: every create and
  destroy is printed, so the two builds must release at the same moments,
  also when an exception unwinds through the routines below. }

uses
  SysUtils;

type
  TNode = class
  public
    Tag: Int;
    constructor Create(ATag: Int);
    destructor Destroy; override;
  end;

constructor TNode.Create(ATag: Int);
begin
  Tag := ATag;
  WriteLn('  create ', Tag);
end;

destructor TNode.Destroy;
begin
  WriteLn('  destroy ', Tag);
  inherited Destroy();
end;

{ Helpers the IR does not cover yet: they stay with upstream in both builds. }

function MakeN(T: Int): TNode;
begin
  Result := TNode.Create(T);
end;

function MakeS(N: Int): string;
begin
  Result := 'str' + IntToStr(N);
end;

procedure Show(const S: string);
begin
  WriteLn('  show ', S);
end;

procedure ShowN(const N: TNode);
begin
  if N = nil then
    WriteLn('  node nil')
  else
    WriteLn('  node ', N.Tag);
end;

procedure Fail(N: Int);
begin
  if N > 0 then
    raise Exception.Create('boom ' + IntToStr(N));
end;

procedure FailWith(const N: TNode; F: Int);
begin
  ShowN(N);
  Fail(F);
end;

{ The routines under test. }

procedure TakeN(N: TNode);
begin
end;

procedure TakeS(S: string);
begin
end;

function PassN(N: TNode): TNode;
begin
  Result := N;
end;

function PassConstN(const N: TNode): TNode;
begin
  Result := N;
end;

function PassS(S: string): string;
begin
  Result := S;
end;

procedure Locals(N: TNode; S: string; F: Int);
var
  M, K: TNode;
  L: string;
begin
  M := N;
  K := M;
  M := nil;
  L := S;
  Show(L);
  L := MakeS(7);
  Show(L);
  K := MakeN(100 + F);
  Fail(F);
  ShowN(K);
  ShowN(M);
end;

procedure ArgTemp(F: Int);
var
  K: TNode;
begin
  TakeN(MakeN(200));
  TakeS(MakeS(8));
  Show(MakeS(9));
  K := MakeN(250);
  FailWith(MakeN(300), F);
  ShowN(K);
end;

procedure Discard;
begin
  MakeN(400);
  MakeS(1);
end;

function Choose(A, B: TNode; First: Boolean): TNode;
begin
  if First then
    Exit(A);
  Result := B;
  Result := MakeN(500);
end;

procedure Swap(var A, B: TNode);
var
  T: TNode;
begin
  T := A;
  A := B;
  B := T;
end;

procedure Reset(out N: TNode; var S: string);
begin
  N := nil;
  S := MakeS(3);
end;

function Keep(N: Int): TNode;
var
  I: Int;
  Cur: TNode;
begin
  for I := 1 to N do
  begin
    Cur := MakeN(600 + I);
    if I = 2 then
      Result := Cur;
  end;
end;

function Nested(F: Int): TNode;
begin
  Result := PassN(PassConstN(MakeN(700)));
  FailWith(PassN(Result), F);
end;

procedure Chain(S: string; F: Int);
var
  T: string;
begin
  T := PassS(PassS(S));
  Show(T);
  Fail(F);
  TakeS(PassS(T));
end;

var
  A, B: TNode;
  S: string;
  I: Int;

begin
  WriteLn('pass');
  A := MakeN(1);
  B := PassN(A);
  TakeN(B);
  B := PassConstN(A);
  S := PassS(MakeS(2));
  Show(S);
  for I := 0 to 1 do
  begin
    WriteLn('locals ', I);
    try
      Locals(A, S, I);
    except
      on E: Exception do
        WriteLn('  caught ', E.Message);
    end;
    WriteLn('argtemp ', I);
    try
      ArgTemp(I);
    except
      on E: Exception do
        WriteLn('  caught ', E.Message);
    end;
    WriteLn('nested ', I);
    try
      B := Nested(I);
      ShowN(B);
    except
      on E: Exception do
        WriteLn('  caught ', E.Message);
    end;
    WriteLn('chain ', I);
    try
      Chain(S, I);
    except
      on E: Exception do
        WriteLn('  caught ', E.Message);
    end;
  end;
  WriteLn('discard');
  Discard();
  WriteLn('choose');
  B := Choose(A, MakeN(2), True);
  ShowN(B);
  B := Choose(A, MakeN(3), False);
  ShowN(B);
  WriteLn('swap');
  B := MakeN(4);
  Swap(A, B);
  ShowN(A);
  ShowN(B);
  WriteLn('reset');
  Reset(A, S);
  Show(S);
  ShowN(A);
  WriteLn('keep');
  A := Keep(3);
  ShowN(A);
  A := Keep(0);
  ShowN(A);
  WriteLn('end');
end.
