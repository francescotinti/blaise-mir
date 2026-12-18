program indrec;
{ A record returned by a call through a routine's address, a closure or a
  method pointer: in a register, in two float registers, in a buffer. }
type
  TColor = record
    R, G, B, A: UInt8;
  end;
  TPoint2 = record
    X, Y: Float64;
  end;
  TRect4 = record
    X, Y, Width, Height: Float64;
  end;
  TPair = record
    Name: string;
    N: Int;
  end;
  TMsgRect = function(AId: Pointer; ASel: Int): TRect4;
  TMsgPoint = function(AId: Pointer; ASel: Int): TPoint2;
  TMsgRectRect = function(AId: Pointer; ASel: Int; ARect: TRect4; AOther: Pointer): TRect4;
  TColorMap = reference to function(const AColor: TColor): TColor;
  TPathColor = reference to function(const APath: string): TColor;
  TPairMaker = function(const AName: string; AN: Int): TPair;
  TRectMethod = function(AScale: Float64): TRect4 of object;
  TItem = class
    FColor: TColor;
    FScale: Float64;
    StatusColor: TPathColor;
    procedure SetColor(const AValue: TColor);
    function Scaled(AScale: Float64): TRect4;
    procedure Paint(const APath: string);
    property TextColor: TColor read FColor write SetColor;
  end;
var
  MsgRect: TMsgRect;
  MsgPoint: TMsgPoint;
  MsgRectRect: TMsgRectRect;
function SendRect(AId: Pointer; ASel: Int): TRect4;
begin
  Result.X := ASel;
  Result.Y := ASel * 2;
  Result.Width := ASel * 10;
  Result.Height := ASel * 20;
end;
function SendPoint(AId: Pointer; ASel: Int): TPoint2;
begin
  Result.X := ASel + 0.5;
  Result.Y := ASel + 1.5;
end;
function SendRectRect(AId: Pointer; ASel: Int; ARect: TRect4; AOther: Pointer): TRect4;
begin
  Result := ARect;
  Result.X := Result.X + ASel;
end;
function MakePair(const AName: string; AN: Int): TPair;
begin
  Result.Name := AName + '!';
  Result.N := AN;
end;
function RectMake(AX, AY, AW, AH: Float64): TRect4;
begin
  Result.X := AX;
  Result.Y := AY;
  Result.Width := AW;
  Result.Height := AH;
end;
function OnScreen(const ARect: TRect4): Boolean;
begin
  Result := ARect.Width > 15;
end;
function MapColor(const AColor: TColor; AMap: TColorMap): TColor;
begin
  if AMap = nil then
    Exit(AColor);
  Result := AMap(AColor);
end;
procedure TItem.SetColor(const AValue: TColor);
begin
  FColor := AValue;
end;
function TItem.Scaled(AScale: Float64): TRect4;
begin
  Result := RectMake(AScale, AScale * 2, FScale, FScale * AScale);
end;
procedure TItem.Paint(const APath: string);
begin
  if StatusColor = nil then
    Exit;
  Self.TextColor := StatusColor(APath);
  FColor := StatusColor(APath + '/x');
end;
procedure Show(const AWhat: string; const ARect: TRect4);
begin
  WriteLn(AWhat, ' ', Trunc(ARect.X), ' ', Trunc(ARect.Y), ' ', Trunc(ARect.Width), ' ',
    Trunc(ARect.Height));
end;
function Height(ASel: Int): Float64;
begin
  Result := MsgRect(nil, ASel).Height;
end;
function Frame(ASel: Int): TRect4;
begin
  Result := MsgRect(nil, ASel);
end;
procedure Run;
var
  B, F: TRect4;
  P: TPoint2;
  C: TColor;
  Item: TItem;
  Maker: TPairMaker;
  Pair: TPair;
  M: TRectMethod;
  Local: TMsgRect;
  I: Int;
begin
  MsgRect := @SendRect;
  MsgPoint := @SendPoint;
  MsgRectRect := @SendRectRect;
  B := MsgRect(nil, 2);
  Show('b', B);
  P := MsgPoint(nil, 3);
  WriteLn(Trunc(P.X * 10), ' ', Trunc(P.Y * 10));
  WriteLn(Trunc(Height(4)));
  Show('frame', Frame(5));
  if not OnScreen(MsgRect(nil, 1)) then
    WriteLn('off screen');
  if OnScreen(MsgRect(nil, 2)) then
    WriteLn('on screen');
  F := MsgRectRect(nil, 7, RectMake(B.X, B.Y, B.Width, B.Height), nil);
  Show('f', F);
  F := MsgRectRect(nil, 1, MsgRect(nil, 3), nil);
  Show('f2', F);
  Local := @SendRect;
  for I := 1 to 2 do
  begin
    F := Local(nil, I);
    Show('loop', F);
  end;
  C.R := 1; C.G := 2; C.B := 3; C.A := 4;
  C := MapColor(C, function(const AColor: TColor): TColor
    begin
      Result := AColor;
      Result.R := AColor.R + 10;
    end);
  WriteLn(C.R, ' ', C.G, ' ', C.B, ' ', C.A);
  C := MapColor(C, nil);
  WriteLn(C.R);
  Item := TItem.Create();
  Item.FScale := 3;
  Item.Paint('none');
  Item.StatusColor := function(const APath: string): TColor
    begin
      Result.R := Length(APath);
      Result.G := 1;
      Result.B := 2;
      Result.A := 3;
    end;
  Item.Paint('abc');
  WriteLn(Item.FColor.R, ' ', Item.TextColor.A);
  M := @Item.Scaled;
  F := M(2);
  Show('method', F);
  Maker := @MakePair;
  Pair := Maker('pair', 7);
  WriteLn(Pair.Name, ' ', Pair.N);
  Pair := Maker(Pair.Name, 8);
  WriteLn(Pair.Name, ' ', Pair.N);
  WriteLn(Maker('direct', 9).Name);
  Item.StatusColor := nil;
  Item.Free();
end;
begin
  Run();
end.
