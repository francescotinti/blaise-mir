program ByRef;

{ Arguments passed by reference: locals, parameters, Result, forwarded var
  parameters, of every width, and strings and objects. }

type
  TKind = (kA, kB, kC);

  TBox = class
  public
    FN: Int;
    destructor Destroy; override;
    procedure Fill(var A: Int32; out B: Int64);
    function Use: Int;
  end;

destructor TBox.Destroy;
begin
  WriteLn('  destroy ', FN);
end;

procedure SetI(var X: Int32; V: Int32);
begin
  X := V;
end;

procedure Bump(var X: Int64);
begin
  X := X * 2 + 1;
end;

procedure Small(var B: Byte; var W: UInt16; var S: Int8; var F: Boolean; var K: TKind);
begin
  B := B + 250;
  W := W + 65000;
  S := S - 100;
  F := not F;
  K := kC;
end;

procedure SetS(var S: string);
begin
  S := S + '!';
end;

procedure OutS(out S: string; out N: Int64);
begin
  S := 'out';
  N := 7;
end;

procedure Swap(var A, B: TBox);
var
  T: TBox;
begin
  T := A;
  A := B;
  B := T;
end;

function Find(const Hay: string; out Index: Int): Boolean;
begin
  Index := Length(Hay) - 1;
  Result := Index >= 0;
end;

procedure TBox.Fill(var A: Int32; out B: Int64);
begin
  A := A + FN;
  B := FN * 1000;
end;

function TBox.Use: Int;
var
  A: Int32;
  B: Int64;
begin
  A := 1;
  Fill(A, B);
  Self.Fill(A, B);
  Result := A + B;
end;

{ Through the IR. }

function Locals(P: Int32): Int;
var
  L: Int32;
  Q: Int64;
begin
  SetI(L, 5);
  SetI(P, L + 1);
  Q := P;
  Bump(Q);
  Bump(Q);
  Result := L * 1000 + P * 100 + Q;
end;

function Widths: Int;
var
  B: Byte;
  W: UInt16;
  S: Int8;
  F: Boolean;
  K: TKind;
begin
  B := 10;
  W := 1000;
  S := -100;
  Small(B, W, S, F, K);
  Result := B + W * 1000 + S * 100000000 + Ord(K) * 10000000000;
  if F then
    Result := -Result;
end;

function IntoResult(N: Int): Int64;
begin
  Result := N;
  Bump(Result);
  while Result < 100 do
    Bump(Result);
end;

function Strings(const A: string): string;
var
  L: string;
  N: Int64;
begin
  L := A;
  SetS(L);
  SetS(Result);
  OutS(L, N);
  Result := Result + L + A;
  Bump(N);
  if N = 15 then
    SetS(Result);
end;

procedure Forward(var X: Int32; var S: string; var Q: Int64);
begin
  SetI(X, X + 9);
  SetS(S);
  Bump(Q);
end;

function Objects(A, B: TBox): Int;
var
  C: TBox;
begin
  C := A;
  Swap(C, B);
  Swap(A, C);
  Result := A.FN * 100 + B.FN * 10 + C.FN;
end;

function Last(const S: string): Int;
var
  I: Int;
begin
  if Find(S, I) then
    Result := I
  else
    Result := -99;
end;

function Loop: Int;
var
  I: Int;
  Acc: Int64;
begin
  Acc := 1;
  for I := 1 to 5 do
    Bump(Acc);
  Result := Acc;
end;

var
  X: Int32;
  S: string;
  Q: Int64;
  A, B: TBox;

begin
  WriteLn(Locals(3), ' ', Widths(), ' ', IntoResult(3));
  WriteLn(Strings('s'));
  X := 1;
  S := 'f';
  Q := 4;
  Forward(X, S, Q);
  WriteLn(X, ' ', S, ' ', Q);
  A := TBox.Create();
  A.FN := 1;
  B := TBox.Create();
  B.FN := 2;
  WriteLn(Objects(A, B), ' ', A.Use(), ' ', Last('abc'), ' ', Last(''), ' ', Loop());
  A := nil;
  WriteLn('end');
end.
