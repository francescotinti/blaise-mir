program ctorargs;

{ A constructor's instance is made once its arguments are evaluated: an
  argument that raises leaves no instance for the unwinding to destroy, and
  so no destructor running on an object whose constructor never ran. }

uses
  SysUtils;

type
  TPart = class
  public
    FName: string;
    constructor Create(const AName: string; AValue: Int64);
    destructor Destroy; override;
  end;

  TPartClass = class of TPart;

  TWide = class(TPart)
  public
    constructor Create(const AName: string; AValue: Int64); override;
  end;

  TNine = class
  public
    FSum: Int64;
    constructor Create(A, B, C, D, E, F, G, H, I: Int64);
    destructor Destroy; override;
  end;

var
  Made: Int64;

constructor TPart.Create(const AName: string; AValue: Int64);
begin
  FName := AName;
  Inc(Made);
  WriteLn('made ', FName, ' ', AValue);
  if AValue < 0 then
    raise Exception.Create('negative in ' + AName);
end;

destructor TPart.Destroy;
begin
  if FName = '' then
    WriteLn('destroyed one never made')
  else
    WriteLn('destroyed ', FName);
  inherited Destroy();
end;

constructor TWide.Create(const AName: string; AValue: Int64);
begin
  inherited Create('wide ' + AName, AValue);
end;

constructor TNine.Create(A, B, C, D, E, F, G, H, I: Int64);
begin
  FSum := A + B + C + D + E + F + G + H + I;
  WriteLn('nine ', FSum);
end;

destructor TNine.Destroy;
begin
  if FSum = 0 then
    WriteLn('destroyed a nine never made')
  else
    WriteLn('destroyed nine ', FSum);
  inherited Destroy();
end;

function Checked(AValue: Int64): Int64;
begin
  WriteLn('argument ', AValue);
  if AValue = 13 then
    raise Exception.Create('thirteen');
  Result := AValue;
end;

function Named(const AName: string): string;
begin
  WriteLn('name ', AName);
  Result := AName + '!';
end;

procedure Plain;
var
  P: TPart;
begin
  P := TPart.Create(Named('a'), Checked(1));
  P.Free();
  try
    P := TPart.Create(Named('b'), Checked(13));
    P.Free();
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    P := TPart.Create(Named('c'), Checked(-1));
    P.Free();
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
end;

procedure ThroughClass(AClass: TPartClass);
var
  P: TPart;
begin
  P := AClass.Create(Named('d'), Checked(2));
  P.Free();
  try
    P := AClass.Create(Named('e'), Checked(13));
    P.Free();
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  try
    AClass.Create(Named('f'), Checked(13));
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
  AClass.Create(Named('g'), Checked(3));
end;

procedure Many;
var
  N: TNine;
begin
  N := TNine.Create(Checked(1), 2, 3, 4, 5, 6, 7, 8, Checked(9));
  N.Free();
  try
    N := TNine.Create(Checked(1), 2, 3, 4, 5, 6, 7, 8, Checked(13));
    N.Free();
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
end;

procedure Nested;
var
  P: TPart;
begin
  { an argument that is itself a constructor call }
  try
    P := TPart.Create(TPart.Create(Named('inner'), Checked(4)).FName, Checked(13));
    P.Free();
  except
    on E: Exception do
      WriteLn('caught ', E.Message);
  end;
end;

begin
  Plain();
  ThroughClass(TPart);
  ThroughClass(TWide);
  Many();
  Nested();
  WriteLn('made in all ', Made);
end.
