program metacreate;
uses SysUtils;
type
  TBase = class
    FN: Int64;
    constructor Create(); virtual;
    procedure AfterConstruction(); override;
    function Size(): Int64; virtual;
    destructor Destroy; override;
  end;
  TBig = class(TBase)
    constructor Create(); override;
    function Size(): Int64; override;
  end;
  TBaseClass = class of TBase;
  TPlain = class
    V: Int64;
    constructor Create(AV: Int64);
  end;
constructor TBase.Create();
begin
  FN := 1;
end;
procedure TBase.AfterConstruction();
begin
  FN := FN + 100;
  WriteLn('after ', FN);
end;
function TBase.Size(): Int64;
begin
  Result := 8;
end;
destructor TBase.Destroy;
begin
  WriteLn('gone ', FN);
  inherited Destroy();
end;
constructor TBig.Create();
begin
  inherited Create();
  FN := FN + 10;
end;
function TBig.Size(): Int64;
begin
  Result := 64;
end;
constructor TPlain.Create(AV: Int64);
begin
  V := AV;
end;
function SizeOf2(C: TBaseClass): Int64;
var
  O: TBase;
begin
  O := C.Create();
  Result := O.Size() + O.FN;
  O.Free();
end;
function Direct(): Int64;
var
  B: TBase;
begin
  B := TBig.Create();
  Result := B.FN;
  B.Free();
  Result := Result + TBig.Create().Size();
end;
begin
  WriteLn(SizeOf2(TBase), ' ', SizeOf2(TBig));
  WriteLn(Direct());
end.
