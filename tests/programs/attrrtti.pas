program attrrtti;
uses SysUtils;
type
  TagAttribute = class(TCustomAttribute)
  private
    FName: string;
  public
    constructor Create(AName: string);
    property Name: string read FName;
  end;
  MarkAttribute = class(TCustomAttribute) end;
  [Tag('klass')]
  TFoo = class(TObject)
  published
    [Tag('one')]
    [Tag('two')]
    procedure Work();
    procedure Plain();
  end;
  TFooClass = class of TFoo;
constructor TagAttribute.Create(AName: string);
begin
  FName := AName;
end;
procedure TFoo.Work();
begin
  WriteLn('work');
end;
procedure TFoo.Plain();
begin
  WriteLn('plain');
end;
function Has(C: TFooClass): Boolean;
begin
  Result := HasClassAttribute(C, TagAttribute) and not HasClassAttribute(C, MarkAttribute);
end;
function ClassTag(C: TFooClass): string;
var
  A: TObject;
begin
  Result := '';
  A := GetClassAttribute(C, TagAttribute);
  if A <> nil then
    Result := TagAttribute(A).Name;
  A := GetClassAttribute(C, MarkAttribute);
  if A = nil then
    Result := Result + '/none';
end;
function MethTags(C: TFooClass; const AMeth: string): string;
var
  I, N: Int32;
  A: TObject;
begin
  Result := '';
  N := MethodAttributeCount(C, AMeth);
  for I := 0 to N - 1 do
  begin
    A := GetMethodAttributeAt(C, AMeth, I);
    if A is TagAttribute then
      Result := Result + TagAttribute(A).Name + ';';
  end;
end;
function FirstTag(C: TFooClass; const AMeth: string): string;
var
  A: TObject;
begin
  Result := '-';
  if HasMethodAttribute(C, AMeth, TagAttribute) then
  begin
    A := GetMethodAttribute(C, AMeth, TagAttribute);
    if A <> nil then
      Result := TagAttribute(A).Name;
  end;
end;
function Addr(F: TFoo; const AName: string): Boolean;
var
  P: Pointer;
begin
  P := MethodAddress(F, AName);
  Result := P <> nil;
end;
function Tmp(): Boolean;
var
  S: string;
begin
  S := GetTempFileName('', 'pr');
  Result := Length(S) > 0;
end;
function Run(const ACmd: string): Int64;
begin
  Result := Exec(ACmd);
  Result := Result + Exec('true');
end;
var
  F: TFoo;
begin
  WriteLn(Has(TFoo));
  WriteLn(ClassTag(TFoo));
  WriteLn(MethTags(TFoo, 'Work'), '|', MethTags(TFoo, 'Plain'));
  WriteLn(FirstTag(TFoo, 'Work'), FirstTag(TFoo, 'Plain'));
  F := TFoo.Create();
  WriteLn(Addr(F, 'Work'), ' ', Addr(F, 'Nope'));
  F.Free();
  WriteLn(Tmp());
  WriteLn(Run('false'));
end.
