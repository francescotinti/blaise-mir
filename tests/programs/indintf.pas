program indintf;

{ An interface returned by a call through a closure, a routine's address
  or a method pointer: assigned to a field, to a local, to Result, passed
  on, called through. }

uses SysUtils;

type
  INamed = interface
    function Name(): string;
  end;

  TNamed = class(TObject, INamed)
  public
    FName: string;
    constructor Create(const AName: string);
    destructor Destroy; override;
    function Name(): string;
  end;

  TProc = reference to procedure();
  TFactory = reference to function(const AName: string): INamed;
  TPlainFactory = function(const AName: string): INamed;
  TMethodFactory = function(const AName: string): INamed of object;

  TOwner = class
  public
    FMake: TFactory;
    FPlain: TPlainFactory;
    FOf: TMethodFactory;
    FThing: INamed;
    FCount: Int64;
    function Build(const AName: string): INamed;
    procedure Renew(const AName: string);
    function Get(const AName: string): INamed;
    function Later(): TProc;
  end;

var
  GlobalFactory: TFactory;

constructor TNamed.Create(const AName: string);
begin
  FName := AName;
end;

destructor TNamed.Destroy;
begin
  WriteLn('gone ', FName);
end;

function TNamed.Name(): string;
begin
  Result := FName;
end;

function PlainMake(const AName: string): INamed;
begin
  Result := TNamed.Create('plain-' + AName);
end;

function TOwner.Build(const AName: string): INamed;
begin
  FCount := FCount + 1;
  Result := TNamed.Create('built-' + AName + IntToStr(FCount));
end;

procedure TOwner.Renew(const AName: string);
begin
  if Assigned(GlobalFactory) then
    FThing := GlobalFactory(AName);
  WriteLn(FThing.Name());
  FThing := FMake(AName + '2');
  WriteLn(FThing.Name());
  FThing := FPlain(AName + '3');
  WriteLn(FThing.Name());
  FThing := FOf(AName + '4');
  WriteLn(FThing.Name());
end;

function TOwner.Get(const AName: string): INamed;
begin
  Result := FMake(AName);
end;

function TOwner.Later(): TProc;
begin
  Result := procedure()
    begin
      Self.FThing := Self.FMake('later');
      WriteLn(Self.FThing.Name());
    end;
end;

procedure Show(N: INamed);
begin
  WriteLn('show ', N.Name());
end;

procedure Run;
var
  O: TOwner;
  L: INamed;
  P: TProc;
  F: TFactory;
begin
  O := TOwner.Create();
  GlobalFactory := function(const AName: string): INamed
    begin
      Result := TNamed.Create('global-' + AName);
    end;
  O.FMake := function(const AName: string): INamed
    begin
      Result := TNamed.Create('made-' + AName);
    end;
  O.FPlain := @PlainMake;
  O.FOf := @O.Build;
  O.Renew('a');
  L := O.Get('b');
  WriteLn(L.Name());
  F := O.FMake;
  L := F('c');
  WriteLn(L.Name());
  Show(F('d'));
  WriteLn(F('e').Name());
  P := O.Later();
  P();
  P := nil;
  L := nil;
  F := nil;
  GlobalFactory := nil;
  O.FMake := nil;
  O.Free();
end;

begin
  Run();
end.
