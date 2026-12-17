program metaglob;
uses SysUtils;
type
  TDisp = class
    Tag: string;
    constructor Create(); virtual;
    function Name(): string; virtual;
  end;
  TDispClass = class of TDisp;
  TOther = class(TDisp)
    constructor Create(); override;
    function Name(): string; override;
  end;
  TKeeper = class
    FClass: TDispClass;
    function Make(): TDisp;
  end;
var
  Chosen: TDispClass;
  HasChosen: Boolean = False;
constructor TDisp.Create();
begin
  Tag := 'base';
end;
function TDisp.Name(): string;
begin
  Result := 'disp ' + Tag;
end;
constructor TOther.Create();
begin
  inherited Create();
  Tag := Tag + '+other';
end;
function TOther.Name(): string;
begin
  Result := 'other ' + Tag;
end;
procedure Choose(C: TDispClass);
begin
  Chosen := C;
  HasChosen := True;
end;
function NewDisp(): TDisp;
begin
  if HasChosen then
    Result := Chosen.Create()
  else
    Result := TDisp.Create();
end;
function TKeeper.Make(): TDisp;
begin
  Result := FClass.Create();
end;
function Local(C: TDispClass): string;
var
  D: TDisp;
begin
  D := C.Create();
  Result := D.Name();
end;
var
  D: TDisp;
  K: TKeeper;
begin
  D := NewDisp();
  WriteLn(D.Name());
  Choose(TOther);
  D := NewDisp();
  WriteLn(D.Name());
  Choose(TDisp);
  WriteLn(NewDisp().Name());
  K := TKeeper.Create();
  K.FClass := TOther;
  WriteLn(K.Make().Name());
  WriteLn(Local(TOther), ' ', Local(TDisp));
  WriteLn(Chosen.Create().Name());
end.
