program recvrec;
uses SysUtils;
type
  TVal = record
    Kind: Int;
    Text: string;
    Ref: TObject;
  end;
  TCtx = class
    Tag: string;
    function Get(const Name: string): TVal; virtual;
    function Plain(N: Int): TVal;
  end;
  TBean = class
    FCtx: TCtx;
    function Need(): TCtx;
    function Session(const Name: string): TVal;
    function Text(const Name: string): string;
    function Both(const Name: string): TVal;
  end;
var
  Seen: Int;
function TCtx.Get(const Name: string): TVal;
begin
  Result.Kind := Length(Name);
  Result.Text := Tag + ':' + Name;
end;
function TCtx.Plain(N: Int): TVal;
begin
  Result.Kind := N;
  Result.Text := IntToStr(N);
end;
function TBean.Need(): TCtx;
begin
  Inc(Seen);
  Result := FCtx;
end;
function Fresh(const T: string): TCtx;
begin
  Result := TCtx.Create();
  Result.Tag := T;
end;
function TBean.Session(const Name: string): TVal;
begin
  Result := Need().Get(Name);
end;
function TBean.Text(const Name: string): string;
var
  V: TVal;
begin
  V := Need().Get(Name);
  if V.Kind = 0 then
    Result := ''
  else
    Result := V.Text;
end;
function TBean.Both(const Name: string): TVal;
begin
  Result := Need().Get(Name);
  Result := Need().Plain(Result.Kind + 1);
end;
function Chain(const Name: string): TVal;
begin
  Result := Fresh('f').Get(LowerCase(Name));
end;
var
  B: TBean;
  V: TVal;
begin
  B := TBean.Create();
  B.FCtx := TCtx.Create();
  B.FCtx.Tag := 'ctx';
  V := B.Session('abc');
  WriteLn(V.Kind, ' ', V.Text);
  WriteLn(B.Text('q'), '|', B.Text(''));
  V := B.Both('four');
  WriteLn(V.Kind, ' ', V.Text);
  V := Chain('XY');
  WriteLn(V.Kind, ' ', V.Text);
  V := Fresh('g').Plain(7);
  WriteLn(V.Kind, ' ', V.Text, ' ', Seen);
end.
