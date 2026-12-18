program nestkinds;

{ Nested routines: one that uses a closure its parent was given, one that
  takes an interface and uses Self, one that makes a closure of its own. }

uses SysUtils;

type
  TTextOf = reference to function(const APath: string; out AText: string): Boolean;
  TLook = reference to function(const AKey: string): Int64;

  IShape = interface
    function Area(): Int64;
    function Name(): string;
  end;

  TSquare = class(TObject, IShape)
  public
    FSide: Int64;
    constructor Create(ASide: Int64);
    destructor Destroy; override;
    function Area(): Int64;
    function Name(): string;
  end;

  TChecker = class
  public
    FTotal: Int64;
    FPrefix: string;
    procedure CheckAll();
    procedure Lookups();
  end;

constructor TSquare.Create(ASide: Int64);
begin
  FSide := ASide;
end;

destructor TSquare.Destroy;
begin
  WriteLn('square ', FSide, ' gone');
  inherited Destroy();
end;

function TSquare.Area(): Int64;
begin
  Result := FSide * FSide;
end;

function TSquare.Name(): string;
begin
  Result := 'square' + IntToStr(FSide);
end;

function Plan(const APath: string; ATextOf: TTextOf): string;
var
  Lines: Int64;

  procedure AddOne(const AName: string);
  var
    S: string;
  begin
    if ATextOf(AName, S) then
    begin
      Lines := Lines + 1;
      Result := Result + '[' + S + ']';
    end;
  end;

begin
  Result := APath + ':';
  Lines := 0;
  AddOne('a');
  AddOne('missing');
  AddOne('b');
  Result := Result + IntToStr(Lines);
end;

procedure TChecker.CheckAll();

  procedure Check(AShape: IShape; const ALabel: string);
  begin
    FTotal := FTotal + AShape.Area();
    WriteLn(FPrefix, ALabel, ' ', AShape.Name(), ' ', AShape.Area());
  end;

begin
  Check(TSquare.Create(2), 'first');
  Check(TSquare.Create(3), 'second');
  WriteLn('total ', FTotal);
end;

function Apply(ALook: TLook; const AKey: string): Int64;
begin
  Result := ALook(AKey);
end;

procedure TChecker.Lookups();

  procedure Check(const AWhat: string; ABase: Int64);
  var
    Scale: Int64;
    Got: Int64;
  begin
    Scale := ABase * 10;
    Got := Apply(function(const AKey: string): Int64
      begin
        Result := Length(AKey) + Scale;
      end, AWhat);
    WriteLn(AWhat, ' ', Got);
  end;

  procedure Tally(const AWhat: string);
  var
    Extra: Int64;
    Pre: string;
  begin
    Extra := FTotal;
    Pre := FPrefix;
    FTotal := FTotal + Apply(function(const AKey: string): Int64
      begin
        Result := Length(AKey) + Length(Pre) + Extra;
      end, AWhat);
    WriteLn(FPrefix, AWhat, ' ', FTotal);
  end;

begin
  Check('one', 1);
  Check('three', 3);
  Tally('four');
  Tally('fifteen');
end;

procedure Run;
var
  C: TChecker;
begin
  WriteLn(Plan('p', function(const APath: string; out AText: string): Boolean
    begin
      Result := APath <> 'missing';
      AText := APath + APath;
    end));
  C := TChecker.Create();
  C.FPrefix := '> ';
  C.CheckAll();
  C.Lookups();
  C.Free();
end;

begin
  Run();
end.
