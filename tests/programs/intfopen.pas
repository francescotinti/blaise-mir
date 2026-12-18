program intfopen;

{ Open arrays given to a method called through an interface: a dynamic
  array, a list written at the call, an open array passed on, beside other
  arguments. }

uses SysUtils;

type
  TRect = record
    X, Y, W, H: Int32;
  end;

  ISurface = interface
    function Name(): string;
  end;

  IWindow = interface
    procedure Present(ASurface: ISurface; const ADamage: array of TRect);
    function Sum(const AValues: array of Int64; AScale: Int64): Int64;
    function Join(const AParts: array of string; const ASep: string): string;
  end;

  TSurface = class(TObject, ISurface)
  public
    function Name(): string;
  end;

  TWindow = class(TObject, IWindow)
  public
    procedure Present(ASurface: ISurface; const ADamage: array of TRect);
    function Sum(const AValues: array of Int64; AScale: Int64): Int64;
    function Join(const AParts: array of string; const ASep: string): string;
  end;

function TSurface.Name(): string;
begin
  Result := 'surface';
end;

procedure TWindow.Present(ASurface: ISurface; const ADamage: array of TRect);
var
  I: Int64;
  A: Int64;
begin
  A := 0;
  for I := 0 to High(ADamage) do
    A := A + ADamage[I].W * ADamage[I].H;
  WriteLn(ASurface.Name(), ' ', Length(ADamage), ' ', A);
end;

function TWindow.Sum(const AValues: array of Int64; AScale: Int64): Int64;
var
  I: Int64;
begin
  Result := 0;
  for I := 0 to High(AValues) do
    Result := Result + AValues[I] * AScale;
end;

function TWindow.Join(const AParts: array of string; const ASep: string): string;
var
  I: Int64;
begin
  Result := '';
  for I := 0 to High(AParts) do
    Result := Result + AParts[I] + ASep;
end;

function Pass(W: IWindow; const AValues: array of Int64): Int64;
begin
  Result := W.Sum(AValues, 3);
end;

function Tag(N: Int64): string;
begin
  WriteLn('tag ', N);
  Result := 't' + IntToStr(N);
end;

procedure Run;
var
  W: IWindow;
  S: ISurface;
  Devs: array of TRect;
  Nums: array of Int64;
begin
  W := TWindow.Create();
  S := TSurface.Create();
  SetLength(Devs, 2);
  Devs[0].W := 3; Devs[0].H := 4;
  Devs[1].W := 5; Devs[1].H := 6;
  W.Present(S, Devs);
  SetLength(Devs, 0);
  W.Present(S, Devs);
  SetLength(Nums, 3);
  Nums[0] := 1; Nums[1] := 2; Nums[2] := 3;
  WriteLn(W.Sum(Nums, 10), ' ', W.Sum([4, 5], 2), ' ', Pass(W, Nums), ' ', Pass(W, [7]));
  WriteLn(W.Join(['a', Tag(1), 'c'], Tag(2)));
end;

begin
  Run();
end.
