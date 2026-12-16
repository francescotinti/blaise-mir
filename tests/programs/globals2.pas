program globals2;
{ Methods called on, and Free of, an object a module-level variable holds;
  the bounds of ordinal types; an integer cast to an object reference. }

uses
  SysUtils, Classes;

type
  TColour = (cRed, cGreen, cBlue);
  TSmall = 3..9;

  TCounter = class
  private
    FCount: Int64;
    FName: string;
  public
    constructor Create(const AName: string);
    procedure Bump(ABy: Int64);
    function Total(): Int64;
    function Describe(): string;
  end;

var
  Shared: TCounter;
  Names: TStringList;

constructor TCounter.Create(const AName: string);
begin
  inherited Create();
  FName := AName;
end;

procedure TCounter.Bump(ABy: Int64);
begin
  FCount := FCount + ABy;
end;

function TCounter.Total(): Int64;
begin
  Result := FCount;
end;

function TCounter.Describe(): string;
begin
  Result := FName + '=' + IntToStr(FCount);
end;

procedure UseShared();
var
  I: Int64;
begin
  for I := 1 to 4 do
    Shared.Bump(I);
  WriteLn(Shared.Total(), ' ', Shared.Describe());
  Names.Add('one');
  Names.Add(Shared.Describe());
  WriteLn(Names.Count, ' ', Names.Strings[1]);
end;

procedure DropShared();
begin
  Shared.Free();
  Names.Free();
  WriteLn(Shared = nil, ' ', Names = nil);
end;

procedure Bounds();
var
  C: TColour;
  B: Byte;
  N: Int64;
begin
  WriteLn(Ord(High(TColour)), ' ', Ord(Low(TColour)), ' ', High(Byte), ' ', Low(Int8), ' ',
    High(Int8), ' ', High(UInt32), ' ', High(TSmall), ' ', Low(TSmall));
  WriteLn(High(Int64), ' ', Low(Int64), ' ', High(Int32), ' ', Low(Int32), ' ', High(UInt16));
  N := 0;
  for C := Low(TColour) to High(TColour) do
    N := N + Ord(C) + 1;
  B := High(B);
  WriteLn(N, ' ', B, ' ', High(Boolean), ' ', Low(Boolean));
end;

procedure Tags();
var
  L: TStringList;
  I: Int64;
begin
  L := TStringList.Create();
  L.AddObject('ident', TObject(1));
  L.AddObject('operator', TObject(2));
  for I := 0 to L.Count - 1 do
    if L.Objects[I] = TObject(1) then
      WriteLn(L.Strings[I], ' is an identifier')
    else
      WriteLn(L.Strings[I], ' is something else');
  L.Free();
end;

begin
  Shared := TCounter.Create('shared');
  Names := TStringList.Create();
  UseShared();
  DropShared();
  Bounds();
  Tags();
end.
