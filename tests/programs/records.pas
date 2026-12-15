program Records;

{ Plain records through the IR: locals, parameters by value, const, var and
  out, fields read and written, nested records, whole-record assignment, and
  records as fields of objects. }

uses
  SysUtils;

type
  TPt = record
    X: Int32;
    Y: Int64;
    B: UInt8;
    Neg: Int8;
    Ok: Boolean;
  end;

  TBox = record
    Lo, Hi: TPt;
    Count: Int;
    Tag: UInt16;
  end;

  THolder = class
  public
    FId: Int;
    FBox: TBox;
    FPt: TPt;
    function Area: Int;
    procedure Grow(N: Int);
    procedure Take(const ABox: TBox);
    function Corner: Int;
  end;

{ A record with managed fields: reached through its address only. }
type
  TTok = record
    Kind: Int;
    Text: string;
    Owner: THolder;
    At: TPt;
  end;

  TLexer = class
  public
    FCur, FPrev: TTok;
    FName: string;
    procedure Advance(const AText: string; AOwner: THolder);
    function Describe: string;
    function Same: Boolean;
  end;

procedure Fill(var T: TTok; const S: string; K: Int);
begin
  T.Text := S + '!';
  T.Kind := K;
  T.At.X := Length(T.Text);
  Inc(T.At.Y, K);
end;

function Show(var T: TTok): string;
begin
  Result := IntToStr(T.Kind) + ':' + T.Text + '@' + IntToStr(T.At.X);
  if T.Owner <> nil then
    Result := Result + '#' + IntToStr(T.Owner.FId);
end;

procedure TLexer.Advance(const AText: string; AOwner: THolder);
begin
  FPrev.Text := FCur.Text;
  FPrev.Kind := FCur.Kind;
  FPrev.Owner := FCur.Owner;
  Fill(FCur, AText, FCur.Kind + 1);
  FCur.Owner := AOwner;
  FName := FName + FCur.Text;
end;

function TLexer.Describe: string;
begin
  Result := Show(FPrev) + ' ' + Show(FCur) + ' ' + FName;
end;

function TLexer.Same: Boolean;
begin
  Result := (FCur.Text = FPrev.Text) or (FCur.Owner = FPrev.Owner);
end;

function Lex(N: Int): string;
var
  L: TLexer;
  H: THolder;
  I: Int;
begin
  L := TLexer.Create();
  H := THolder.Create();
  H.FId := N;
  for I := 1 to N do
    if I mod 2 = 0 then
      L.Advance(IntToStr(I), H)
    else
      L.Advance('w' + IntToStr(I), nil);
  Result := L.Describe();
  if L.Same() then
    Result := Result + ' same';
  L.FCur.Text := '';
  L.FCur.Owner := nil;
  L.Free();
  H.Free();
end;

function Sum(P: TPt): Int;
begin
  P.X := P.X + 1000;
  Result := P.X + P.Y + P.B + P.Neg;
  if P.Ok then
    Result := -Result;
end;

function SumConst(const P: TPt): Int;
begin
  Result := P.X + P.Y + P.B + P.Neg;
end;

procedure Move(var P: TPt; DX: Int; DY: Int64);
begin
  P.X := P.X + DX;
  P.Y := P.Y + DY;
  Inc(P.B);
  Dec(P.Neg, 3);
  P.Ok := not P.Ok;
end;

procedure Make(out P: TPt; N: Int);
begin
  P.X := N;
  P.Y := N * 2;
  P.B := 250;
  P.Neg := -100;
  P.Ok := N > 5;
end;

function Span(B: TBox; const C: TBox): Int;
begin
  B.Hi.X := B.Hi.X + C.Lo.X;
  Result := B.Hi.X - B.Lo.X + (C.Hi.Y - C.Lo.Y) + B.Count + C.Tag;
end;

procedure Widen(var B: TBox; N: Int);
begin
  Move(B.Lo, -N, -N);
  Move(B.Hi, N, N);
  Inc(B.Count);
  B.Tag := B.Tag + 65530;
end;

{ the copy a by-value parameter makes must not reach the caller's record }
function Alias(P: TPt; var Q: TPt): Int;
begin
  Q.X := 77;
  Result := P.X;
end;

function THolder.Area: Int;
begin
  Result := (FBox.Hi.X - FBox.Lo.X) * (FBox.Hi.Y - FBox.Lo.Y);
end;

procedure THolder.Grow(N: Int);
begin
  Widen(FBox, N);
  FPt := FBox.Hi;
  FPt.X := FPt.X + FId;
end;

procedure THolder.Take(const ABox: TBox);
begin
  FBox := ABox;
  FBox.Count := FBox.Count + 100;
end;

function THolder.Corner: Int;
begin
  Result := Sum(FBox.Lo) + SumConst(FPt);
end;

function Locals(N: Int): Int;
var
  P, Q: TPt;
  B, C: TBox;
  I: Int;
begin
  Result := P.X + Q.Y + B.Count;
  Make(P, N);
  Q := P;
  Move(Q, 1, 1);
  B.Lo := P;
  B.Hi := Q;
  B.Count := 3;
  C := B;
  Widen(C, 10);
  for I := 1 to 3 do
  begin
    Move(P, I, I);
    B.Hi := P;
  end;
  Result := Result + Sum(P) + SumConst(Q) + Span(B, C) + Span(C, B) + Alias(P, P) + P.X +
    C.Tag + C.Hi.B + C.Lo.Neg;
end;

function Objects(N: Int): Int;
var
  H: THolder;
  B: TBox;
begin
  H := THolder.Create();
  H.FId := N;
  Make(B.Lo, 1);
  Make(B.Hi, 9);
  H.Take(B);
  H.Grow(2);
  H.FBox.Hi.Y := H.FBox.Hi.Y + 1;
  Inc(H.FPt.X, 5);
  Result := H.Area() + H.Corner() + H.FBox.Count + H.FPt.X + B.Count;
  H.Free();
end;

begin
  WriteLn(Locals(1), ' ', Locals(8), ' ', Locals(-300));
  WriteLn(Objects(4), ' ', Objects(40));
  WriteLn(Lex(1));
  WriteLn(Lex(4));
  WriteLn(Lex(7));
end.
