program classrefs;
uses SysUtils;
type
  TBase = class
  public
    constructor Create(); virtual;
    function Name(): string; virtual;
  end;
  TBaseClass = class of TBase;
  TDer = class(TBase)
  public
    constructor Create(); override;
    function Name(): string; override;
  end;
constructor TBase.Create();
begin
end;
function TBase.Name(): string;
begin
  Result := 'base';
end;
constructor TDer.Create();
begin
  inherited Create();
end;
function TDer.Name(): string;
begin
  Result := 'der';
end;
function Make(AClass: TBaseClass): string;
var
  O: TBase;
  C: TBaseClass;
begin
  C := AClass;
  O := C.Create();
  Result := O.Name();
  if C = TDer then
    Result := Result + '!';
  O.Free();
end;
function Same(A, B: TBaseClass): Boolean;
begin
  Result := (A = B) or (A = nil) or (B <> TBase);
end;
type
  THolder = class
    Cls: TBaseClass;
    function Get(): TBaseClass;
  end;
function THolder.Get(): TBaseClass;
begin
  Result := Cls;
end;
function Pick(N: Int64): TBaseClass;
begin
  if N = 0 then
    Result := TBase
  else
    Result := TDer;
end;
begin
  WriteLn(Same(TBase, TDer), Same(TBase, TBase), Same(nil, TBase));
  WriteLn(Make(TBase), ' ', Make(TDer), ' ', Make(Pick(0)), ' ', Make(Pick(1)));
end.
