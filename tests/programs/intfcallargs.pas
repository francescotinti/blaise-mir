program intfcallargs;
{ A method called through an interface with arguments of every kind a
  direct call takes: records by value and const, floats of both widths,
  an interface, an object for an interface, a closure, and a float back. }
uses
  SysUtils;
type
  TRectF = record
    Left, Top, Width, Height: Float32;
  end;
  TColor = record
    R, G, B, A: UInt8;
  end;
  TNamed = record
    Name: string;
    Count: Int;
  end;
  TStep = reference to function(A: Int): Int;
  ILabel = interface
    function Text(): string;
  end;
  ICanvas = interface
    procedure FillRect(const R: TRectF; const C: TColor);
    procedure Line(X1, Y1: Float32; X2, Y2: Float64; AWidth: Float32);
    procedure Note(N: TNamed; const M: TNamed);
    procedure Title(const L: ILabel; ATimes: Int);
    function Scale(F: Float32): Float32;
    function Area(const R: TRectF): Float64;
    function Apply(S: TStep; A: Int): Int;
    procedure Mixed(A: Int; F: Float32; const S: string; const C: TColor; D: Float64; B: Boolean);
  end;
  TLabel = class(TObject, ILabel)
    FText: string;
    constructor Create(const AText: string);
    destructor Destroy(); override;
    function Text(): string;
  end;
  TCanvas = class(TObject, ICanvas)
    FZoom: Float32;
    procedure FillRect(const R: TRectF; const C: TColor);
    procedure Line(X1, Y1: Float32; X2, Y2: Float64; AWidth: Float32);
    procedure Note(N: TNamed; const M: TNamed);
    procedure Title(const L: ILabel; ATimes: Int);
    function Scale(F: Float32): Float32;
    function Area(const R: TRectF): Float64;
    function Apply(S: TStep; A: Int): Int;
    procedure Mixed(A: Int; F: Float32; const S: string; const C: TColor; D: Float64; B: Boolean);
  end;

constructor TLabel.Create(const AText: string);
begin
  FText := AText;
end;
destructor TLabel.Destroy();
begin
  WriteLn('label gone: ', FText);
  inherited Destroy();
end;
function TLabel.Text(): string;
begin
  Result := FText;
end;

procedure TCanvas.FillRect(const R: TRectF; const C: TColor);
begin
  WriteLn('fill ', FloatToStr(R.Left), ' ', FloatToStr(R.Top), ' ', FloatToStr(R.Width), ' ',
    FloatToStr(R.Height), ' rgba ', C.R, ' ', C.G, ' ', C.B, ' ', C.A);
end;
procedure TCanvas.Line(X1, Y1: Float32; X2, Y2: Float64; AWidth: Float32);
begin
  WriteLn('line ', FloatToStr(X1), ' ', FloatToStr(Y1), ' ', FloatToStr(X2), ' ', FloatToStr(Y2),
    ' ', FloatToStr(AWidth));
end;
procedure TCanvas.Note(N: TNamed; const M: TNamed);
begin
  N.Name := N.Name + '!';
  WriteLn('note ', N.Name, ' ', N.Count, ' ', M.Name, ' ', M.Count);
end;
procedure TCanvas.Title(const L: ILabel; ATimes: Int);
begin
  if L = nil then
    WriteLn('title none ', ATimes)
  else
    WriteLn('title ', L.Text(), ' ', ATimes);
end;
function TCanvas.Scale(F: Float32): Float32;
begin
  Result := F * FZoom;
end;
function TCanvas.Area(const R: TRectF): Float64;
begin
  Result := R.Width * R.Height;
end;
function TCanvas.Apply(S: TStep; A: Int): Int;
begin
  Result := S(S(A));
end;
procedure TCanvas.Mixed(A: Int; F: Float32; const S: string; const C: TColor; D: Float64; B: Boolean);
begin
  WriteLn('mixed ', A, ' ', FloatToStr(F), ' ', S, ' ', C.G, ' ', FloatToStr(D), ' ', B);
end;

function Rect(L, T, W, H: Float32): TRectF;
begin
  Result.Left := L;
  Result.Top := T;
  Result.Width := W;
  Result.Height := H;
end;
function Rgb(R, G, B: Int): TColor;
begin
  Result.R := UInt8(R);
  Result.G := UInt8(G);
  Result.B := UInt8(B);
  Result.A := 255;
end;
function Named(const S: string; N: Int): TNamed;
begin
  Result.Name := S + IntToStr(N);
  Result.Count := N;
end;
function MakeLabel(const S: string): ILabel;
begin
  Result := TLabel.Create(S);
end;

procedure Draw(const C: ICanvas);
var
  R: TRectF;
  Col: TColor;
  N: TNamed;
  L: ILabel;
  Obj: TLabel;
  K: Int;
  F: Float32;
begin
  R := Rect(1.5, 2.5, 30.0, 40.0);
  Col := Rgb(10, 20, 30);
  C.FillRect(R, Col);
  C.FillRect(Rect(0.0, 0.25, 8.0, 9.0), Rgb(1, 2, 3));
  F := 2.5;
  C.Line(F, F * 2.0, 7, F, 1);
  N := Named('n', 5);
  C.Note(N, N);
  C.Note(Named('tmp', 1), Named('other', 2));
  WriteLn(N.Name);
  L := MakeLabel('kept');
  C.Title(L, 1);
  C.Title(nil, 2);
  Obj := TLabel.Create('object');
  C.Title(Obj, 3);
  Obj.Free();
  WriteLn(FloatToStr(C.Scale(1.5)), ' ', FloatToStr(C.Area(R)), ' ', FloatToStr(C.Scale(F) + C.Area(Rect(0.0, 0.0, 2.0, 3.0))));
  K := 10;
  WriteLn(C.Apply(function(A: Int): Int begin Result := A * 2 + K; end, 1));
  C.Mixed(7, F, 'text' + IntToStr(K), Col, 0.125, True);
end;

var
  Cv: TCanvas;
begin
  Cv := TCanvas.Create();
  Cv.FZoom := 3.0;
  Draw(Cv);
end.
