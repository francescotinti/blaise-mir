program Methods;

{ Methods, fields and method calls: every routine that creates an object or
  prints stays with upstream; the rest goes through the IR. }

uses
  SysUtils;

type
  TKind = (kLeaf, kPair, kOther);

  TShape = class
  private
    FName: string;
    FSides: Int32;
    FTag: Byte;
    FOn: Boolean;
    FKind: TKind;
    FBig: Int64;
    FNext: TShape;
    function GetSides: Int32;
    procedure SetSides(AValue: Int32);
  public
    constructor Create(const AName: string; ASides: Int32);
    destructor Destroy; override;
    function Area: Int; virtual;
    function Describe: Int; virtual;
    function Name: string;
    function Next: TShape;
    function Twice: Int;
    function Sum(A, B: Int): Int;
    procedure Link(ANext: TShape);
    procedure Rename(const AName: string);
    procedure Touch(ATag: Byte; AOn: Boolean; AKind: TKind);
    function Packed1: Int;
    function Last: TShape;
    function Count: Int;
    function Self2: TShape;
    property Sides: Int32 read GetSides write SetSides;
    property Big: Int64 read FBig write FBig;
  end;

  TSquare = class(TShape)
  public
    function Area: Int; override;
    function Describe: Int; override;
  end;

  TCube = class(TSquare)
  public
    function Area: Int; override;
  end;

constructor TShape.Create(const AName: string; ASides: Int32);
begin
  FName := AName;
  FSides := ASides;
  FBig := 1;
end;

destructor TShape.Destroy;
begin
  WriteLn('  destroy ', FName);
  inherited Destroy();
end;

function TShape.GetSides: Int32;
begin
  Result := FSides;
end;

procedure TShape.SetSides(AValue: Int32);
begin
  FSides := AValue;
  FBig := FBig * 2;
end;

function TShape.Area: Int;
begin
  Result := FSides;
end;

function TShape.Describe: Int;
begin
  Result := Area() * 10 + Twice();
end;

function TShape.Name: string;
begin
  Result := FName;
end;

function TShape.Next: TShape;
begin
  Result := FNext;
end;

function TShape.Twice: Int;
begin
  Result := Self.FSides * 2;
end;

function TShape.Sum(A, B: Int): Int;
begin
  Result := A + B + FSides;
end;

procedure TShape.Link(ANext: TShape);
begin
  FNext := ANext;
end;

procedure TShape.Rename(const AName: string);
begin
  FName := AName;
end;

procedure TShape.Touch(ATag: Byte; AOn: Boolean; AKind: TKind);
begin
  FTag := ATag + 250;
  FOn := AOn;
  FKind := AKind;
  Inc(FSides);
end;

function TShape.Packed1: Int;
begin
  Result := FTag * 1000 + Ord(FKind) * 10;
  if FOn then
    Result := Result + 1;
end;

function TShape.Last: TShape;
begin
  Result := Self;
  while Result.FNext <> nil do
    Result := Result.FNext;
end;

function TShape.Count: Int;
var
  S: TShape;
begin
  S := Self;
  while S <> nil do
  begin
    Inc(Result);
    S := S.Next();
  end;
end;

function TShape.Self2: TShape;
begin
  Result := Self;
end;

function TSquare.Area: Int;
begin
  Result := Sides * Sides;
end;

function TSquare.Describe: Int;
begin
  Result := inherited Describe() + 5;
end;

function TCube.Area: Int;
begin
  Result := inherited Area() * FSides;
end;

{ Standalone routines working on objects. }

function AreaOf(S: TShape): Int;
begin
  Result := S.Area();
end;

function SidesOf(const S: TShape): Int;
begin
  Result := S.Sides;
end;

procedure Grow(S: TShape; By: Int32);
begin
  S.Sides := S.Sides + By;
end;

function NextSides(S: TShape): Int;
begin
  Result := S.FNext.FSides + S.Next().Sides + S.Next().Twice();
end;

function ChainSum(S: TShape): Int;
begin
  while S <> nil do
  begin
    Result := Result + S.Area();
    S := S.FNext;
  end;
end;

procedure Relink(A, B: TShape);
begin
  A.FNext := B;
  B.FNext := nil;
end;

procedure SetBig(S: TShape; V: Int64);
begin
  S.Big := V;
  S.FBig := S.Big + 1;
end;

function NameOf(S: TShape): string;
begin
  Result := S.Name();
end;

procedure CopyName(Src, Dst: TShape);
begin
  Dst.FName := Src.FName;
  Dst.Rename(Src.Name());
end;

function LastOf(S: TShape): TShape;
begin
  Result := S.Last().Self2();
end;

function DescribeLast(S: TShape): Int;
begin
  Result := S.Last().Describe();
end;

{ Kept with upstream. }

function Make(const AName: string; ASides: Int32; ADim: Int): TShape;
begin
  if ADim = 3 then
    Result := TCube.Create(AName, ASides)
  else if ADim = 2 then
    Result := TSquare.Create(AName, ASides)
  else
    Result := TShape.Create(AName, ASides);
end;

var
  A, B, C, L: TShape;

begin
  A := Make('a', 3, 1);
  B := Make('b', 4, 2);
  C := Make('c', 2, 3);
  WriteLn(AreaOf(A), ' ', AreaOf(B), ' ', AreaOf(C));
  WriteLn(A.Describe(), ' ', B.Describe(), ' ', C.Describe());
  WriteLn(SidesOf(A), ' ', A.Twice(), ' ', A.Sum(10, 20));
  Grow(A, 5);
  WriteLn(SidesOf(A), ' ', A.Big);
  A.Link(B);
  B.Link(C);
  WriteLn(NextSides(A), ' ', ChainSum(A), ' ', A.Count(), ' ', C.Count());
  A.Touch(10, True, kPair);
  WriteLn(A.Packed1(), ' ', A.Sides);
  A.Touch(1, False, kOther);
  WriteLn(A.Packed1(), ' ', A.Sides);
  SetBig(B, 4000000000);
  WriteLn(B.Big);
  WriteLn(NameOf(A), NameOf(A.Last()), LastOf(A).Name());
  WriteLn(DescribeLast(A));
  CopyName(A, C);
  WriteLn(NameOf(C));
  L := LastOf(A);
  WriteLn(L = C);
  L := nil;
  WriteLn('relink');
  Relink(A, B);
  C := nil;
  WriteLn('unlink');
  A.Link(nil);
  B := nil;
  WriteLn('end');
end.
