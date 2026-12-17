{ The data of a module that describes its classes and interfaces: the name
  strings, the tables of published methods and of attributes, the type
  information, the virtual method tables, the interface tables with the
  lists of them, and the small routines an interface table names to reach a
  virtual method.  Written from the declarations alone, in the layout
  upstream's x86-64 backend gives them, one block for each label, so that a
  block can be laid beside upstream's and compared. }
unit mir.data;

interface

uses
  Classes, SysUtils, StrUtils, contnrs, Generics.Collections, uAST, uSymbolTable, blaise.codegen;

type
  EDataError = class(Exception);

  { What one label heads: the lines before it that belong to it (alignment,
    binding), the label, the lines after. }
  TDataBlock = class
  public
    Name: string;
    Section: string;      { 'data', 'rodata', 'text' }
    Lines: TStringList;
    constructor Create(const AName, ASection: string);
    destructor Destroy; override;
    { The section's name on a line, then the lines. }
    function Text: string;
  end;

  { Where a string literal's block is: the label of the pool entry that
    holds AValue. }
  TDataStrings = class
  public
    function LabelOf(const AValue: string): string; virtual; abstract;
  end;

  TDataWriter = class
  private
    FBlocks: TObjectList;
    FByName: TDictionary<string, TDataBlock>;
    FClaimed: TDictionary<string, Boolean>;   { generic instances already written }
    FSysDone: Boolean;                        { TObject and TCustomAttribute are written }
    FProgram: string;
    FUnit: string;                            { the module being written }
    FProgSym: TSymbolTable;
    FCur: TDataBlock;
    function Open(const ASection, AName: string; AAlign: Int; const ABind: string): Boolean;
    procedure Emit(const ALine: string);
    procedure Quad(const AValue: string);
    function Bind(AWeak: Boolean): string;
    procedure NameString(const ASym, AText: string);
    function OwnerPrefix(const AOwner: string): string;
    function DeclSym(ADecl: TTypeDecl): string;
    function TypeSym(AType: TTypeDesc): string;
    function NameSym(const AName: string): string;
    function AttrClassSym(AType: TTypeDesc; const AName: string): string;
    function DescOf(ADecl: TTypeDecl; ASym: TSymbolTable): TRecordTypeDesc;
    function Implements(AClass: TRecordTypeDesc): Boolean;
    function ItabIntfs(AClass: TRecordTypeDesc): TObjectList;
    function Claim(const AKey: string): Boolean;
    function OwnInstances(AList: TObjectList): TObjectList;
    procedure AttrTables(ADef: TClassTypeDef; const ASym: string; out AAttrs, AMethAttrs: string);
    procedure VTable(AClass: TRecordTypeDesc; const ASym, ABind: string);
    procedure ClassSection(ADecls, AGen: TObjectList; ASym: TSymbolTable);
    function ResolveEntry(AClass: TRecordTypeDesc; AIntf: TInterfaceTypeDesc;
      const AMeth: string; out ASlot: Int; out ASym: string; out ARet: TTypeDesc): Boolean;
    function EntryRef(AClass: TRecordTypeDesc; AIntf: TInterfaceTypeDesc; AIndex: Int;
      const AItab: string): string;
    function MethodRef(AClass: TRecordTypeDesc; ADecl: TTypeDecl; const AMeth: string;
      ADecls: TObjectList): string;
    procedure Itabs(AClass: TRecordTypeDesc; AIntfs: TObjectList; const ASym, ABind: string;
      ADecl: TTypeDecl; ADecls: TObjectList; ADef: TClassTypeDef);
    procedure InterfaceSection(ADecls, AGen, AGenIntf: TObjectList; ASym: TSymbolTable);
    function StrRef(const AValue: string): string;
    function VarPrefix(const AOwner: string): string;
    procedure Head(const ASection, AName: string; AAlign: Int; const ABind: string);
    procedure ZeroVar(const AName: string; AType: TTypeDesc; const ABind: string);
    procedure ThreadZeroVar(const AName: string; AType: TTypeDesc; const ABind: string);
    procedure InitVar(const ASection, AName: string; AType: TTypeDesc; AInit: TConstDecl;
      const ABind: string);
    procedure BlockVars(ABlock: TBlock; AClash: TStringList);
    procedure StaticVars(AFields: TObjectList; const ABind: string);
    function ElemDirective(const AElemType: string): string;
    procedure ConstArray(const ALabel: string; AConst: TConstDecl; AGlobal: Boolean);
    procedure BodyConsts(ABody: TBlock);
    procedure MemberConsts(AConsts: TObjectList; const AType: string);
    procedure BlockConsts(ABlock: TBlock);
    procedure GenericStatics(AInstances, ARecInstances: TObjectList);
  public
    Strings: TDataStrings;   { not owned; needed once a value names a string }
    constructor Create(const AProgram: string; AProgSym: TSymbolTable);
    destructor Destroy; override;
    { TObject's and TCustomAttribute's tables are another module's to write }
    procedure SkipSystem();
    procedure AddUnit(AUnit: TUnit);
    procedure AddProgram(AProg: TProgram);
    function Count: Int;
    function Block(AIndex: Int): TDataBlock;
    function Has(const AName: string): Boolean;
  end;

{ What goes before a class's name in its symbols: its unit's name with the
  dots as underscores, unless the unit is the program AProgram or one of
  those whose classes carry no unit name. }
function ClassOwnerPrefix(const AProgram, AOwner: string): string;
{ The stem of the symbols of the class or interface AType: an instance of a
  generic one has no unit in it. }
function ClassTypeSym(const AProgram: string; AType: TTypeDesc): string;

implementation

const
  STRING_HEADER = 24;

function ClassOwnerPrefix(const AProgram, AOwner: string): string;
var
  I: Int;
begin
  Result := '';
  if (AOwner = '') or ((AProgram <> '') and SameText(AOwner, AProgram)) or
     SameText(AOwner, 'System') or
     ((Length(AOwner) >= 4) and SameText(Copy(AOwner, 0, 4), 'rtl.')) or
     ((Length(AOwner) >= 7) and SameText(Copy(AOwner, 0, 7), 'blaise_')) then
    Exit;
  for I := 0 to Length(AOwner) - 1 do
    if Copy(AOwner, I, 1) = '.' then
      Result := Result + '_'
    else
      Result := Result + Copy(AOwner, I, 1);
  Result := Result + '_';
end;

function ClassTypeSym(const AProgram: string; AType: TTypeDesc): string;
begin
  if Pos('<', AType.Name) >= 0 then
    Result := CodegenMangle(AType.Name)
  else
    Result := ClassOwnerPrefix(AProgram, AType.OwningUnit) + CodegenMangle(AType.Name);
end;

function ImplSym(const AImpl: string): string;
begin
  { a name may come with the '$' another backend puts before it }
  if (Length(AImpl) > 0) and (Copy(AImpl, 0, 1) = '$') then
    Result := CodegenMangle(Copy(AImpl, 1, Length(AImpl) - 1))
  else
    Result := CodegenMangle(AImpl);
end;

function RoutineSym(ADecl: TMethodDecl): string;
begin
  if ADecl = nil then
    Result := ''
  else if ADecl.IsExternal and (ADecl.ExternalName <> '') then
    Result := ADecl.ExternalName
  else if ADecl.ResolvedEmitName <> '' then
    Result := CodegenMangle(ADecl.ResolvedEmitName)
  else
    Result := CodegenMangle(ADecl.Name);
end;

function MethodSym(ADecl: TMethodDecl; const AType: string): string;
begin
  if ADecl.ResolvedEmitName <> '' then
    Result := CodegenMangle(ADecl.ResolvedEmitName)
  else
    Result := CodegenMangle(AType + '_' + ADecl.Name);
end;

function FindMethod(ADef: TClassTypeDef; const AName: string): TMethodDecl;
var
  I: Int;
begin
  Result := nil;
  for I := 0 to ADef.Methods.Count - 1 do
    if SameText(TMethodDecl(ADef.Methods.Items[I]).Name, AName) then
      Exit(TMethodDecl(ADef.Methods.Items[I]));
end;

{ One letter for each parameter of a published method, which the test
  runner reads to call it with typed arguments; '' for none. }
function ParamSig(ADecl: TMethodDecl): string;
var
  I: Int;
  Par: TMethodParam;
begin
  Result := '';
  for I := 0 to ADecl.Params.Count - 1 do
  begin
    Par := TMethodParam(ADecl.Params.Items[I]);
    if Par.IsVarParam or Par.IsOutParam or Par.IsOpenArray or (Par.ResolvedType = nil) then
      Result := Result + 'x'
    else
      case Par.ResolvedType.Kind of
        tyInteger, tyUInt32, tySmallInt, tyInt8, tyWord, tyByte, tyEnum:
          Result := Result + 'i';
        tyInt64, tyUInt64:
          Result := Result + 'I';
        tyBoolean:
          Result := Result + 'b';
        tyString:
          Result := Result + 's';
        tyDouble, tySingle:
          Result := Result + 'd';
      else
        Result := Result + 'x';
      end;
  end;
end;

function PublishedCount(ADef: TClassTypeDef): Int;
var
  I: Int;
begin
  Result := 0;
  for I := 0 to ADef.Methods.Count - 1 do
    if TMethodDecl(ADef.Methods.Items[I]).IsPublished then
      Inc(Result);
end;

{ Whether a result of this type comes back through a buffer whose address
  takes the first argument register, which moves Self to the second. }
function ResultByBuffer(AType: TTypeDesc): Boolean;
begin
  Result := False;
  if AType = nil then
    Exit;
  if (AType.Kind = tyInterface) or (AType.Kind = tyStaticArray) or
     ((AType.Kind = tySet) and TSetTypeDesc(AType).IsJumbo()) then
    Exit(True);
  if AType.Kind = tyRecord then
    Result := RecretClassify(TRecordTypeDesc(AType)) = rcSret;
end;

function DeclaresIntf(AClass: TRecordTypeDesc; AIntf: TInterfaceTypeDesc): Boolean;
var
  J: Int;
  Walk: TInterfaceTypeDesc;
begin
  Result := False;
  for J := 0 to AClass.ImplementsCount() - 1 do
  begin
    Walk := AClass.ImplementsIntfAt(J);
    while Walk <> nil do
    begin
      if Walk = AIntf then
        Exit(True);
      Walk := Walk.Parent;
    end;
  end;
end;

{ TDataBlock }

constructor TDataBlock.Create(const AName, ASection: string);
begin
  inherited Create();
  Name := AName;
  Section := ASection;
  Lines := TStringList.Create();
end;

destructor TDataBlock.Destroy;
begin
  Lines.Free();
  inherited Destroy();
end;

function TDataBlock.Text: string;
var
  I: Int;
  SB: TStringBuilder;
begin
  SB := TStringBuilder.Create();
  try
    SB.Append(Section);
    for I := 0 to Lines.Count - 1 do
    begin
      SB.AppendByte(10);
      SB.Append(Lines.Strings[I]);
    end;
    Result := SB.ToString();
  finally
    SB.Free();
  end;
end;

{ TDataWriter }

constructor TDataWriter.Create(const AProgram: string; AProgSym: TSymbolTable);
begin
  inherited Create();
  FBlocks := TObjectList.Create(True);
  FByName := TDictionary<string, TDataBlock>.Create();
  FClaimed := TDictionary<string, Boolean>.Create();
  FProgram := AProgram;
  FProgSym := AProgSym;
end;

destructor TDataWriter.Destroy;
begin
  FClaimed.Free();
  FByName.Free();
  FBlocks.Free();
  inherited Destroy();
end;

function TDataWriter.Count: Int;
begin
  Result := FBlocks.Count;
end;

function TDataWriter.Block(AIndex: Int): TDataBlock;
begin
  Result := TDataBlock(FBlocks.Items[AIndex]);
end;

function TDataWriter.Has(const AName: string): Boolean;
begin
  Result := FByName.ContainsKey(AName);
end;

{ Start the block of the label AName; False, and nothing is written until
  the next one, when the label already has its block. }
function TDataWriter.Open(const ASection, AName: string; AAlign: Int; const ABind: string): Boolean;
begin
  FCur := nil;
  if FByName.ContainsKey(AName) then
    Exit(False);
  FCur := TDataBlock.Create(AName, ASection);
  FBlocks.Add(FCur);
  FByName.Add(AName, FCur);
  if AAlign > 0 then
    FCur.Lines.Add('.balign ' + IntToStr(AAlign));
  if ABind <> '' then
    FCur.Lines.Add(ABind + ' ' + AName);
  FCur.Lines.Add(AName + ':');
  Result := True;
end;

procedure TDataWriter.Emit(const ALine: string);
begin
  if FCur <> nil then
    FCur.Lines.Add(#9 + ALine);
end;

procedure TDataWriter.Quad(const AValue: string);
begin
  Emit('.quad ' + AValue);
end;

{ A class of a unit whose symbols carry no unit name is defined again by
  every object that names it, so its symbols are weak. }
function TDataWriter.Bind(AWeak: Boolean): string;
begin
  if AWeak then
    Result := '.weak'
  else
    Result := '.globl';
end;

{ A name as a string value nothing ever frees: the header a string's
  routines read, the bytes, a zero. }
procedure TDataWriter.NameString(const ASym, AText: string);
begin
  if not Open('data', '__cn_' + CodegenMangle(ASym), 8, '') then
    Exit;
  Quad(IntToStr(Length(AText)));
  Emit('.long 0');
  Emit('.long -1');
  Quad(IntToStr(Length(AText)));
  Emit('.ascii "' + AText + '"');
  Emit('.byte 0');
end;

function TDataWriter.OwnerPrefix(const AOwner: string): string;
begin
  Result := ClassOwnerPrefix(FProgram, AOwner);
end;

{ The stem of a class or interface declared in the module being written. }
function TDataWriter.DeclSym(ADecl: TTypeDecl): string;
begin
  Result := OwnerPrefix(FUnit) + CodegenMangle(ADecl.Name);
end;

{ The stem of a class or interface from its descriptor: an instance of a
  generic one has no unit in it. }
function TDataWriter.TypeSym(AType: TTypeDesc): string;
begin
  if Pos('<', AType.Name) >= 0 then
    Result := CodegenMangle(AType.Name)
  else
    Result := OwnerPrefix(AType.OwningUnit) + CodegenMangle(AType.Name);
end;

function TDataWriter.NameSym(const AName: string): string;
var
  Sym: TSymbol;
begin
  Result := '';
  if (Pos('<', AName) < 0) and (FProgSym <> nil) then
  begin
    Sym := FProgSym.Lookup(AName);
    if Sym <> nil then
      Result := OwnerPrefix(Sym.OwningUnit);
  end;
  Result := Result + CodegenMangle(AName);
end;

function TDataWriter.AttrClassSym(AType: TTypeDesc; const AName: string): string;
begin
  if (AType is TMetaClassTypeDesc) and (TMetaClassTypeDesc(AType).BaseClass <> nil) then
    AType := TMetaClassTypeDesc(AType).BaseClass;
  if (AType <> nil) and (AType.Kind in [tyClass, tyInterface, tyRecord]) and (AType.Name <> '') then
    Result := TypeSym(AType)
  else
    Result := NameSym(AName);
end;

function TDataWriter.DescOf(ADecl: TTypeDecl; ASym: TSymbolTable): TRecordTypeDesc;
var
  T: TTypeDesc;
  Saved: string;
begin
  Result := nil;
  T := TTypeDesc(ADecl.ResolvedDesc);
  if (T = nil) and (ASym <> nil) then
  begin
    { looked up as the module itself sees it, which includes the classes of
      its implementation section }
    Saved := ASym.DefineOwningUnit;
    ASym.DefineOwningUnit := FUnit;
    T := ASym.FindType(ADecl.Name);
    ASym.DefineOwningUnit := Saved;
  end;
  if (T <> nil) and (T is TRecordTypeDesc) then
    Result := TRecordTypeDesc(T);
end;

function TDataWriter.Implements(AClass: TRecordTypeDesc): Boolean;
begin
  Result := False;
  while AClass <> nil do
  begin
    if AClass.ImplementsCount() > 0 then
      Exit(True);
    AClass := AClass.Parent;
  end;
end;

{ The interfaces a class needs a table for: its own, its ancestors', and
  the ancestors of each, once each, in the order both the tables and the
  list of them follow.  The caller frees it. }
function TDataWriter.ItabIntfs(AClass: TRecordTypeDesc): TObjectList;
var
  Walk: TInterfaceTypeDesc;
  J: Int;
begin
  Result := TObjectList.Create(False);
  while AClass <> nil do
  begin
    for J := 0 to AClass.ImplementsCount() - 1 do
    begin
      Walk := AClass.ImplementsIntfAt(J);
      while Walk <> nil do
      begin
        if Result.IndexOf(Walk) < 0 then
          Result.Add(Walk);
        Walk := Walk.Parent;
      end;
    end;
    AClass := AClass.Parent;
  end;
end;

function TDataWriter.Claim(const AKey: string): Boolean;
begin
  Result := not FClaimed.ContainsKey(AKey);
  if Result then
    FClaimed.Add(AKey, True);
end;

{ The instances of generic classes in AList that no module before this one
  wrote.  The caller frees the list. }
function TDataWriter.OwnInstances(AList: TObjectList): TObjectList;
var
  I: Int;
begin
  Result := TObjectList.Create(False);
  if AList = nil then
    Exit;
  for I := 0 to AList.Count - 1 do
    if (AList.Items[I] is TGenericInstance) and
       Claim(TGenericInstance(AList.Items[I]).TypeName) then
      Result.Add(AList.Items[I]);
end;

procedure TDataWriter.AttrTables(ADef: TClassTypeDef; const ASym: string;
  out AAttrs, AMethAttrs: string);
var
  J, K, N: Int;
  AU: TAttributeUse;
  MD: TMethodDecl;
begin
  AAttrs := '0';
  AMethAttrs := '0';
  N := 0;
  for J := 0 to ADef.AttrUses.Count - 1 do
    if TAttributeUse(ADef.AttrUses.Items[J]).ThunkDecl <> nil then
      Inc(N);
  if N > 0 then
  begin
    Open('data', 'attrs_' + ASym, 8, '');
    Quad(IntToStr(N));
    for J := 0 to ADef.AttrUses.Count - 1 do
    begin
      AU := TAttributeUse(ADef.AttrUses.Items[J]);
      if AU.ThunkDecl = nil then
        Continue;
      Quad('typeinfo_' + AttrClassSym(AU.ResolvedClassType, AU.ResolvedClassName));
      Quad(RoutineSym(TMethodDecl(AU.ThunkDecl)));
    end;
    AAttrs := 'attrs_' + ASym;
  end;
  N := 0;
  for J := 0 to ADef.Methods.Count - 1 do
  begin
    MD := TMethodDecl(ADef.Methods.Items[J]);
    if not MD.IsPublished then
      Continue;
    for K := 0 to MD.AttrUses.Count - 1 do
      if TAttributeUse(MD.AttrUses.Items[K]).ThunkDecl <> nil then
        Inc(N);
  end;
  if N > 0 then
  begin
    for J := 0 to ADef.Methods.Count - 1 do
    begin
      MD := TMethodDecl(ADef.Methods.Items[J]);
      if MD.IsPublished and (MD.AttrUses.Count > 0) then
        NameString(MD.Name, MD.Name);
    end;
    Open('data', 'methattrs_' + ASym, 8, '');
    Quad(IntToStr(N));
    for J := 0 to ADef.Methods.Count - 1 do
    begin
      MD := TMethodDecl(ADef.Methods.Items[J]);
      if not MD.IsPublished then
        Continue;
      for K := 0 to MD.AttrUses.Count - 1 do
      begin
        AU := TAttributeUse(MD.AttrUses.Items[K]);
        if AU.ThunkDecl = nil then
          Continue;
        Quad('__cn_' + CodegenMangle(MD.Name) + ' + ' + IntToStr(STRING_HEADER));
        Quad('typeinfo_' + AttrClassSym(AU.ResolvedClassType, AU.ResolvedClassName));
        Quad(RoutineSym(TMethodDecl(AU.ThunkDecl)));
      end;
    end;
    AMethAttrs := 'methattrs_' + ASym;
  end;
end;

procedure TDataWriter.VTable(AClass: TRecordTypeDesc; const ASym, ABind: string);
var
  S: Int;
  E: TVTableEntry;
begin
  if not AClass.HasVTable() then
    Exit;
  Open('data', 'vtable_' + ASym, 8, ABind);
  Quad('typeinfo_' + ASym);
  for S := 0 to AClass.VTableCount() - 1 do
  begin
    E := AClass.VTableEntryAt(S);
    if E.IsAbstract then
      Quad('_AbstractMethodError')
    else
      Quad(ImplSym(E.ImplName));
  end;
end;

{ The classes of one list of declarations, with the instances of generic
  classes that go with it. }
procedure TDataWriter.ClassSection(ADecls, AGen: TObjectList; ASym: TSymbolTable);
var
  I, J: Int;
  TD: TTypeDecl;
  RT: TRecordTypeDesc;
  CD: TClassTypeDef;
  MD: TMethodDecl;
  GI: TGenericInstance;
  Sys: Boolean;
  CSym, Parent, Impl, Meth, Attrs, MethAttrs, B: string;
begin
  Sys := not FSysDone;
  B := Bind(IsUnmangledUnit(FUnit));
  if Sys then
  begin
    NameString('TObject', 'TObject');
    NameString('TCustomAttribute', 'TCustomAttribute');
  end;
  for I := 0 to ADecls.Count - 1 do
  begin
    TD := TTypeDecl(ADecls.Items[I]);
    if not (TD.Def is TClassTypeDef) then
      Continue;
    if DescOf(TD, ASym) = nil then
      Continue;
    CD := TClassTypeDef(TD.Def);
    CSym := DeclSym(TD);
    NameString(CSym, TD.Name);
    if PublishedCount(CD) = 0 then
      Continue;
    for J := 0 to CD.Methods.Count - 1 do
    begin
      MD := TMethodDecl(CD.Methods.Items[J]);
      if not MD.IsPublished then
        Continue;
      NameString(MD.Name, MD.Name);
      if ParamSig(MD) <> '' then
        NameString('__sig_' + TD.Name + '_' + MD.Name, ParamSig(MD));
    end;
    Open('data', 'methods_' + CSym, 8, B);
    Quad(IntToStr(PublishedCount(CD)));
    for J := 0 to CD.Methods.Count - 1 do
    begin
      MD := TMethodDecl(CD.Methods.Items[J]);
      if not MD.IsPublished then
        Continue;
      Quad('__cn_' + CodegenMangle(MD.Name) + ' + ' + IntToStr(STRING_HEADER));
      Quad(MethodSym(MD, TD.Name));
      if ParamSig(MD) <> '' then
        Quad('__cn_' + CodegenMangle('__sig_' + TD.Name + '_' + MD.Name) + ' + ' +
          IntToStr(STRING_HEADER))
      else
        Quad('0');
    end;
  end;
  for I := 0 to AGen.Count - 1 do
  begin
    GI := TGenericInstance(AGen.Items[I]);
    NameString(NameSym(GI.TypeName), GI.TypeName);
  end;
  if Sys then
  begin
    Open('data', 'typeinfo_TObject', 8, '.globl');
    Quad('0');
    Quad('0');
    Quad('__cn_TObject + ' + IntToStr(STRING_HEADER));
    Quad('0');
    Quad('8');
    Quad('_FieldCleanup_TObject');
    Quad('vtable_TObject');
    Quad('0');
    Quad('0');
    Open('data', 'typeinfo_TCustomAttribute', 8, '.globl');
    Quad('typeinfo_TObject');
    Quad('0');
    Quad('__cn_TCustomAttribute + ' + IntToStr(STRING_HEADER));
    Quad('0');
    Quad('8');
    Quad('_FieldCleanup_TCustomAttribute');
    Quad('vtable_TCustomAttribute');
    Quad('0');
    Quad('0');
  end;
  for I := 0 to ADecls.Count - 1 do
  begin
    TD := TTypeDecl(ADecls.Items[I]);
    if not (TD.Def is TClassTypeDef) then
      Continue;
    RT := DescOf(TD, ASym);
    if RT = nil then
      Continue;
    CD := TClassTypeDef(TD.Def);
    CSym := DeclSym(TD);
    if RT.Parent <> nil then
      Parent := 'typeinfo_' + TypeSym(RT.Parent)
    else
      Parent := '0';
    if Implements(RT) then
      Impl := 'impllist_' + CSym
    else
      Impl := '0';
    if PublishedCount(CD) > 0 then
      Meth := 'methods_' + CSym
    else
      Meth := '0';
    AttrTables(CD, CSym, Attrs, MethAttrs);
    Open('data', 'typeinfo_' + CSym, 8, B);
    Quad(Parent);
    Quad(Impl);
    Quad('__cn_' + CodegenMangle(CSym) + ' + ' + IntToStr(STRING_HEADER));
    Quad(Meth);
    Quad(IntToStr(RT.TotalSize()));
    Quad('_FieldCleanup_' + CSym);
    Quad('vtable_' + CSym);
    Quad(Attrs);
    Quad(MethAttrs);
  end;
  for I := 0 to AGen.Count - 1 do
  begin
    GI := TGenericInstance(AGen.Items[I]);
    RT := TRecordTypeDesc(GI.TypeDesc);
    CSym := NameSym(GI.TypeName);
    if RT.Parent <> nil then
      Parent := 'typeinfo_' + TypeSym(RT.Parent)
    else
      Parent := '0';
    if RT.ImplementsCount() > 0 then
      Impl := 'impllist_' + CSym
    else
      Impl := '0';
    Open('data', 'typeinfo_' + CSym, 8, '.weak');
    Quad(Parent);
    Quad(Impl);
    Quad('__cn_' + CSym + ' + ' + IntToStr(STRING_HEADER));
    Quad('0');
    Quad(IntToStr(RT.TotalSize()));
    Quad('_FieldCleanup_' + CSym);
    Quad('vtable_' + CSym);
    Quad('0');
    Quad('0');
  end;
  if Sys then
  begin
    Open('data', 'vtable_TObject', 8, '.globl');
    Quad('typeinfo_TObject');
    Quad('TObject_Destroy');
    Quad('TObject_ToString');
    Quad('TObject_AfterConstruction');
    Open('data', 'vtable_TCustomAttribute', 8, '.globl');
    Quad('typeinfo_TCustomAttribute');
    Quad('TObject_Destroy');
    Quad('TObject_ToString');
    Quad('TObject_AfterConstruction');
  end;
  for I := 0 to ADecls.Count - 1 do
  begin
    TD := TTypeDecl(ADecls.Items[I]);
    if not (TD.Def is TClassTypeDef) then
      Continue;
    RT := DescOf(TD, ASym);
    if RT <> nil then
      VTable(RT, DeclSym(TD), B);
  end;
  for I := 0 to AGen.Count - 1 do
  begin
    GI := TGenericInstance(AGen.Items[I]);
    VTable(TRecordTypeDesc(GI.TypeDesc), NameSym(GI.TypeName), '.weak');
  end;
  FSysDone := True;
end;

{ Which routine answers the interface method AMeth for the class: the one
  of the nearest class, from the one that lists the interface upward, that
  declares it.  ASlot is its place in the virtual method table, or -1 for a
  method that is not virtual. }
function TDataWriter.ResolveEntry(AClass: TRecordTypeDesc; AIntf: TInterfaceTypeDesc;
  const AMeth: string; out ASlot: Int; out ASym: string; out ARet: TTypeDesc): Boolean;
var
  Scope, Walk: TRecordTypeDesc;
  E: TVTableEntry;
  Impl: string;
  I: Int;
begin
  Result := False;
  ASlot := -1;
  ASym := '';
  ARet := nil;
  if AClass = nil then
    Exit;
  Scope := AClass;
  while (Scope <> nil) and not DeclaresIntf(Scope, AIntf) do
    Scope := Scope.Parent;
  if Scope = nil then
    Scope := AClass;
  Walk := Scope;
  while Walk <> nil do
  begin
    ASym := Walk.FindMethodSym(AMeth);
    if ASym <> '' then
      Break;
    Walk := Walk.Parent;
  end;
  if ASym = '' then
    Exit;
  Result := True;
  { newest first: the slot of a method introduced again comes after the
    one it hides }
  for I := Walk.VTableCount() - 1 downto 0 do
  begin
    E := Walk.VTableEntryAt(I);
    Impl := E.ImplName;
    if (Impl <> '') and (Copy(Impl, 0, 1) = '$') then
      Impl := Copy(Impl, 1, Length(Impl) - 1);
    if SameText(Impl, ASym) then
    begin
      ASlot := I;
      ARet := E.RetType;
      Exit;
    end;
  end;
end;

{ What an interface table's entry names: the routine itself for a method
  that is not virtual, and for a virtual one a few instructions, written
  here beside the table, that jump through the object's own table; '' when
  the descriptors do not name the method. }
function TDataWriter.EntryRef(AClass: TRecordTypeDesc; AIntf: TInterfaceTypeDesc;
  AIndex: Int; const AItab: string): string;
var
  Slot: Int;
  Sym, RetName, SelfReg: string;
  Ret: TTypeDesc;
  T: TDataBlock;
begin
  Result := '';
  if not ResolveEntry(AClass, AIntf, AIntf.MethodName(AIndex), Slot, Sym, Ret) then
    Exit;
  if Slot < 0 then
    Exit(CodegenMangle(Sym));
  RetName := AIntf.MethodReturnTypeName(AIndex);
  if (Ret = nil) and (RetName <> '') and (FProgSym <> nil) then
  begin
    Ret := FProgSym.FindType(RetName);
    if Ret = nil then
      raise EDataError.Create('unknown result type ' + RetName + ' of the interface method ' +
        AIntf.MethodName(AIndex));
  end;
  if ResultByBuffer(Ret) then
    SelfReg := '%rsi'
  else
    SelfReg := '%rdi';
  Result := AItab + '_ivt' + IntToStr(AIndex);
  if FByName.ContainsKey(Result) then
    Exit;
  T := TDataBlock.Create(Result, 'text');
  FBlocks.Add(T);
  FByName.Add(Result, T);
  T.Lines.Add('.balign 16');
  T.Lines.Add(Result + ':');
  T.Lines.Add(#9'movq (' + SelfReg + '), %r11');
  T.Lines.Add(#9'movq ' + IntToStr((Slot + 1) * 8) + '(%r11), %r11');
  T.Lines.Add(#9'jmp *%r11');
end;

function TDataWriter.MethodRef(AClass: TRecordTypeDesc; ADecl: TTypeDecl; const AMeth: string;
  ADecls: TObjectList): string;
var
  Slot, I: Int;
  E: TVTableEntry;
  Cur: TTypeDecl;
  CD: TClassTypeDef;
  MD: TMethodDecl;
  CurName, Sym: string;
  Anc: TRecordTypeDesc;
begin
  if AClass <> nil then
  begin
    Slot := AClass.FindVTableSlot(AMeth);
    if Slot >= 0 then
    begin
      E := AClass.VTableEntryAt(Slot);
      if (E <> nil) and (E.ImplName <> '') then
        Exit(ImplSym(E.ImplName));
    end;
  end;
  Cur := ADecl;
  while Cur <> nil do
  begin
    if not (Cur.Def is TClassTypeDef) then
      Break;
    CD := TClassTypeDef(Cur.Def);
    MD := FindMethod(CD, AMeth);
    if MD <> nil then
      Exit(MethodSym(MD, Cur.Name));
    CurName := CD.ParentName;
    Cur := nil;
    if (CurName <> '') and (ADecls <> nil) then
      for I := 0 to ADecls.Count - 1 do
        if SameText(TTypeDecl(ADecls.Items[I]).Name, CurName) then
        begin
          Cur := TTypeDecl(ADecls.Items[I]);
          Break;
        end;
  end;
  Anc := AClass;
  while Anc <> nil do
  begin
    Sym := Anc.FindMethodSym(AMeth);
    if Sym <> '' then
      Exit(CodegenMangle(Sym));
    Anc := Anc.Parent;
  end;
  raise EDataError.Create('no implementation of the interface method ' + AMeth);
end;

{ The interface tables of one class and the list of them the runtime
  searches for a cast.  ADecl and ADecls for a declared class, ADef for an
  instance of a generic one. }
procedure TDataWriter.Itabs(AClass: TRecordTypeDesc; AIntfs: TObjectList;
  const ASym, ABind: string; ADecl: TTypeDecl; ADecls: TObjectList; ADef: TClassTypeDef);
var
  J, K: Int;
  Intf: TInterfaceTypeDesc;
  Itab, Ref, Meth: string;
  MD: TMethodDecl;
  Refs: TStringList;
begin
  for J := 0 to AIntfs.Count - 1 do
  begin
    Intf := TInterfaceTypeDesc(AIntfs.Items[J]);
    Itab := 'itab_' + ASym + '_' + TypeSym(Intf);
    Refs := TStringList.Create();
    try
      for K := 0 to Intf.MethodCount() - 1 do
      begin
        Meth := Intf.MethodName(K);
        Ref := EntryRef(AClass, Intf, K, Itab);
        if Ref = '' then
        begin
          if (AClass.FindVTableSlot(Meth) >= 0) and
             AClass.VTableEntryAt(AClass.FindVTableSlot(Meth)).IsAbstract then
            Ref := '_AbstractMethodError'
          else if ADef <> nil then
          begin
            MD := FindMethod(ADef, Meth);
            if (MD <> nil) and (MD.ResolvedEmitName <> '') then
              Ref := CodegenMangle(MD.ResolvedEmitName)
            else
              Ref := MethodRef(AClass, nil, Meth, nil);
          end
          else
            Ref := MethodRef(AClass, ADecl, Meth, ADecls);
        end;
        Refs.Add(Ref);
      end;
      Open('data', Itab, 8, ABind);
      for K := 0 to Refs.Count - 1 do
        Quad(Refs.Strings[K]);
    finally
      Refs.Free();
    end;
  end;
  Open('data', 'impllist_' + ASym, 8, ABind);
  for J := 0 to AIntfs.Count - 1 do
  begin
    Intf := TInterfaceTypeDesc(AIntfs.Items[J]);
    Quad('typeinfo_' + TypeSym(Intf));
    Quad('itab_' + ASym + '_' + TypeSym(Intf));
  end;
  Quad('0');
end;

procedure TDataWriter.InterfaceSection(ADecls, AGen, AGenIntf: TObjectList; ASym: TSymbolTable);
var
  I: Int;
  TD: TTypeDecl;
  RT: TRecordTypeDesc;
  GI: TGenericInstance;
  GII: TGenericInterfaceInstance;
  Intfs: TObjectList;
  B: string;
begin
  B := Bind(IsUnmangledUnit(FUnit));
  { an interface's type information is one word nobody reads: its address
    is what names the interface }
  for I := 0 to ADecls.Count - 1 do
  begin
    TD := TTypeDecl(ADecls.Items[I]);
    if not (TD.Def is TInterfaceTypeDef) then
      Continue;
    Open('data', 'typeinfo_' + DeclSym(TD), 8, B);
    Quad('0');
  end;
  for I := 0 to AGenIntf.Count - 1 do
  begin
    GII := TGenericInterfaceInstance(AGenIntf.Items[I]);
    if not Claim('intf:' + GII.InstName) then
      Continue;
    Open('data', 'typeinfo_' + CodegenMangle(GII.InstName), 8, '.weak');
    Quad('0');
  end;
  for I := 0 to ADecls.Count - 1 do
  begin
    TD := TTypeDecl(ADecls.Items[I]);
    if not (TD.Def is TClassTypeDef) then
      Continue;
    RT := DescOf(TD, ASym);
    if (RT = nil) or not Implements(RT) then
      Continue;
    Intfs := ItabIntfs(RT);
    try
      Itabs(RT, Intfs, DeclSym(TD), B, TD, ADecls, nil);
    finally
      Intfs.Free();
    end;
  end;
  for I := 0 to AGen.Count - 1 do
  begin
    GI := TGenericInstance(AGen.Items[I]);
    RT := TRecordTypeDesc(GI.TypeDesc);
    if (RT = nil) or not Implements(RT) then
      Continue;
    Intfs := ItabIntfs(RT);
    try
      Itabs(RT, Intfs, NameSym(GI.TypeName), '.weak', nil, nil, GI.ClassDef);
    finally
      Intfs.Free();
    end;
  end;
end;

function TDataWriter.StrRef(const AValue: string): string;
var
  L: string;
begin
  if Strings = nil then
    raise EDataError.Create('a string in the data and no pool to put it in');
  L := Strings.LabelOf(AValue);
  if L = '' then
    raise EDataError.Create('a string in the data that the pool does not hold');
  Result := L + ' + ' + IntToStr(STRING_HEADER);
end;

{ What goes before a variable's name in its label: its unit's name, unless
  the unit is the program or one whose symbols carry no unit name. }
function TDataWriter.VarPrefix(const AOwner: string): string;
begin
  Result := '';
  if (AOwner = '') or ((FProgram <> '') and SameText(AOwner, FProgram)) then
    Exit;
  Result := MangleUnitPrefix(AOwner);
end;

procedure TDataWriter.Head(const ASection, AName: string; AAlign: Int; const ABind: string);
begin
  Open(ASection, AName, AAlign, ABind);
end;

function IsFatProcedural(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and (AType.Kind = tyProcedural) and
    (TProceduralTypeDesc(AType).IsMethodPtr or TProceduralTypeDesc(AType).IsReference);
end;

function IsJumbo(AType: TTypeDesc): Boolean;
begin
  Result := (AType <> nil) and (AType.Kind = tySet) and TSetTypeDesc(AType).IsJumbo();
end;

function ScalarSize(AType: TTypeDesc): Int;
begin
  if AType = nil then
    Exit(8);
  case AType.Kind of
    tyByte, tyInt8, tyBoolean:
      Result := 1;
    tySmallInt, tyWord:
      Result := 2;
    tyInteger, tyUInt32, tyEnum, tySingle:
      Result := 4;
    tySet:
      if TSetTypeDesc(AType).IsJumbo() then
        Result := TSetTypeDesc(AType).RawSize()
      else if TSetTypeDesc(AType).BitCount > 32 then
        Result := 8
      else
        Result := 4;
  else
    Result := 8;
  end;
end;

{ A variable that starts as zeros, outside any thread's storage. }
procedure TDataWriter.ZeroVar(const AName: string; AType: TTypeDesc; const ABind: string);
begin
  if IsFatProcedural(AType) then
  begin
    Head('data', AName, 8, ABind);
    Quad('0');
    Quad('0');
  end
  else if (AType <> nil) and (AType.Kind = tyInterface) then
  begin
    { two words under two labels; the alignment and both bindings come
      before the first }
    if FByName.ContainsKey(AName + '_obj') then
      Exit;
    FCur := TDataBlock.Create(AName + '_obj', 'data');
    FBlocks.Add(FCur);
    FByName.Add(FCur.Name, FCur);
    FCur.Lines.Add('.balign 8');
    FCur.Lines.Add(ABind + ' ' + AName + '_obj');
    FCur.Lines.Add(ABind + ' ' + AName + '_itab');
    FCur.Lines.Add(AName + '_obj:');
    Quad('0');
    Head('data', AName + '_itab', 0, '');
    Quad('0');
  end
  else if (AType <> nil) and (IsJumbo(AType) or (AType.Kind in [tyRecord, tyStaticArray])) then
  begin
    Head('data', AName, 8, ABind);
    Emit('.skip ' + IntToStr(AType.RawSize()));
  end
  else if (AType <> nil) and (AType.Kind = tyDouble) then
  begin
    Head('data', AName, 8, ABind);
    Emit('.double 0.0');
  end
  else if (AType <> nil) and (AType.Kind = tySingle) then
  begin
    Head('data', AName, 4, ABind);
    Emit('.float 0.0');
  end
  else
    case ScalarSize(AType) of
      1:
        begin
          Head('data', AName, 1, ABind);
          Emit('.byte 0');
        end;
      2:
        begin
          Head('data', AName, 2, ABind);
          Emit('.word 0');
        end;
      8:
        begin
          Head('data', AName, 8, ABind);
          Quad('0');
        end;
    else
      Head('data', AName, 4, ABind);
      Emit('.long 0');
    end;
end;

{ The same in a thread's storage, where space is set aside and nothing is
  written. }
procedure TDataWriter.ThreadZeroVar(const AName: string; AType: TTypeDesc; const ABind: string);
var
  Sz: Int;
begin
  if (AType <> nil) and (AType.Kind = tyInterface) then
  begin
    if FByName.ContainsKey(AName + '_obj') then
      Exit;
    FCur := TDataBlock.Create(AName + '_obj', 'tbss');
    FBlocks.Add(FCur);
    FByName.Add(FCur.Name, FCur);
    FCur.Lines.Add('.balign 8');
    FCur.Lines.Add(ABind + ' ' + AName + '_obj');
    FCur.Lines.Add(ABind + ' ' + AName + '_itab');
    FCur.Lines.Add(AName + '_obj:');
    Emit('.skip 8');
    Head('tbss', AName + '_itab', 0, '');
    Emit('.skip 8');
    Exit;
  end;
  if IsFatProcedural(AType) then
    Sz := 16
  else if (AType <> nil) and (IsJumbo(AType) or (AType.Kind in [tyRecord, tyStaticArray])) then
    Sz := AType.RawSize()
  else if (AType <> nil) and (AType.Kind = tyDouble) then
    Sz := 8
  else
  begin
    Sz := ScalarSize(AType);
    if Sz < 4 then
      Sz := 4;
  end;
  if Sz >= 8 then
    Head('tbss', AName, 8, ABind)
  else
    Head('tbss', AName, Sz, ABind);
  Emit('.skip ' + IntToStr(Sz));
end;

{ A variable declared with a value. }
procedure TDataWriter.InitVar(const ASection, AName: string; AType: TTypeDesc;
  AInit: TConstDecl; const ABind: string);
var
  J, At, Off, Kind, Size: Int;
  Value, Dir: string;
  SAT: TStaticArrayTypeDesc;
begin
  if (AType.Kind = tyRecord) and (AInit.RecordImage <> nil) then
  begin
    Head(ASection, AName, 8, ABind);
    At := 0;
    for J := 0 to AInit.RecordImage.Count - 1 do
    begin
      DecodeRecordImageEntry(AInit.RecordImage.Strings[J], Off, Kind, Size, Value);
      if Off > At then
        Emit('.skip ' + IntToStr(Off - At));
      if Kind = Ord('s') then
        Quad(StrRef(Value))
      else if Kind = Ord('b') then
        Emit('.byte ' + Value)
      else if Kind = Ord('h') then
        Emit('.word ' + Value)
      else if Kind = Ord('w') then
        Emit('.long ' + Value)
      else if Kind = Ord('f') then
        Emit('.float ' + Value)
      else if Kind = Ord('d') then
        Emit('.double ' + Value)
      else
        Quad(Value);
      At := Off + Size;
    end;
    if AType.RawSize() > At then
      Emit('.skip ' + IntToStr(AType.RawSize() - At));
    Exit;
  end;
  if (AType.Kind = tyStaticArray) and AInit.IsArrayConst then
  begin
    SAT := TStaticArrayTypeDesc(AType);
    while SAT.ElementType.Kind = tyStaticArray do
      SAT := TStaticArrayTypeDesc(SAT.ElementType);
    Head(ASection, AName, 8, ABind);
    if SAT.ElementType.Kind = tyString then
    begin
      for J := 0 to AInit.ArrayElements.Count - 1 do
        Quad(StrRef(AInit.ArrayElements.Strings[J]));
      Exit;
    end;
    case SAT.ElementType.Kind of
      tyByte, tyInt8, tyBoolean:
        Dir := '.byte ';
      tySmallInt, tyWord:
        Dir := '.word ';
      tyInt64, tyUInt64, tyPointer, tyPChar:
        Dir := '.quad ';
      tyDouble:
        Dir := '.double ';
      tySingle:
        Dir := '.float ';
    else
      Dir := '.long ';
    end;
    for J := 0 to AInit.ArrayElements.Count - 1 do
      Emit(Dir + AInit.ArrayElements.Strings[J]);
    Exit;
  end;
  if AInit.IsSet and (AType.Kind = tySet) then
  begin
    Head(ASection, AName, 8, ABind);
    if TSetTypeDesc(AType).IsJumbo() then
    begin
      for J := 0 to AInit.ConstSetBytes.Count - 1 do
        Emit('.byte ' + AInit.ConstSetBytes.Strings[J]);
      if AType.RawSize() > AInit.ConstSetBytes.Count then
        Emit('.skip ' + IntToStr(AType.RawSize() - AInit.ConstSetBytes.Count));
    end
    else if AType.RawSize() > 4 then
      Quad(IntToStr(AInit.IntVal))
    else
      Emit('.long ' + IntToStr(AInit.IntVal));
    Exit;
  end;
  if AType.IsString() then
  begin
    Head(ASection, AName, 8, ABind);
    Quad(StrRef(AInit.StrVal));
    Exit;
  end;
  case AType.Kind of
    tyDouble:
      begin
        Head(ASection, AName, 8, ABind);
        Emit('.double ' + AInit.StrVal);
      end;
    tySingle:
      begin
        Head(ASection, AName, 4, ABind);
        Emit('.float ' + AInit.StrVal);
      end;
    tyByte, tyInt8, tyBoolean:
      begin
        Head(ASection, AName, 1, ABind);
        Emit('.byte ' + IntToStr(AInit.IntVal));
      end;
    tySmallInt, tyWord:
      begin
        Head(ASection, AName, 2, ABind);
        Emit('.word ' + IntToStr(AInit.IntVal));
      end;
    tyInt64, tyUInt64, tyPointer, tyPChar:
      begin
        Head(ASection, AName, 8, ABind);
        Quad(IntToStr(AInit.IntVal));
      end;
  else
    { a 32-bit one is global whatever its unit }
    Head(ASection, AName, 4, '.globl');
    Emit('.long ' + IntToStr(AInit.IntVal));
  end;
end;

{ The variables one block declares.  AClash, for the program, names those
  that share a name with a routine and take a label of their own. }
procedure TDataWriter.BlockVars(ABlock: TBlock; AClash: TStringList);
var
  I, J: Int;
  VD: TVarDecl;
  T: TTypeDesc;
  Name, B: string;
begin
  B := Bind(IsUnmangledUnit(FUnit));
  for I := 0 to ABlock.Decls.Count - 1 do
  begin
    VD := TVarDecl(ABlock.Decls.Items[I]);
    T := VD.ResolvedType;
    if T = nil then
      Continue;
    if not (T.Kind in [tyInteger, tyUInt32, tyInt64, tyUInt64, tyInt8, tySmallInt, tyWord,
                       tyByte, tyBoolean, tyEnum, tyDouble, tySingle, tyRecord, tyStaticArray,
                       tyClass, tyProcedural, tyPointer, tyString, tyPChar, tyDynArray,
                       tyInterface, tyMetaClass, tySet]) then
      Continue;
    for J := 0 to VD.Names.Count - 1 do
    begin
      Name := VD.Names.Strings[J];
      if (AClash <> nil) and (AClash.IndexOf(Name) >= 0) then
        Name := '__pv_' + Name
      else
        Name := VarPrefix(FUnit) + Name;
      if VD.IsThreadVar then
      begin
        if VD.InitConst <> nil then
          InitVar('tdata', Name, T, VD.InitConst, B)
        else
          ThreadZeroVar(Name, T, B);
        { what a thread's end runs for one that holds references: next,
          the routine, whether it is already on the thread's list }
        if ArcScopeExitReleaseKind(T) <> arkNone then
        begin
          Head('data', '_tvn_' + Name, 8, B);
          Quad('0');
          Quad('_tvf_' + Name);
          Quad('0');
        end;
      end
      else if VD.InitConst <> nil then
        InitVar('data', Name, T, VD.InitConst, B)
      else
        ZeroVar(Name, T, B);
    end;
  end;
end;

{ The variables a class or record declares for itself rather than for each
  instance. }
procedure TDataWriter.StaticVars(AFields: TObjectList; const ABind: string);
var
  I: Int;
  F: TFieldDecl;
begin
  if AFields = nil then
    Exit;
  for I := 0 to AFields.Count - 1 do
  begin
    F := TFieldDecl(AFields.Items[I]);
    if F.IsClassVar and (F.ClassVarEmitName <> '') and (F.ResolvedType <> nil) then
      ZeroVar(F.ClassVarEmitName, F.ResolvedType, ABind);
  end;
end;

procedure TDataWriter.GenericStatics(AInstances, ARecInstances: TObjectList);
var
  I: Int;
begin
  if AInstances <> nil then
    for I := 0 to AInstances.Count - 1 do
      if TGenericInstance(AInstances.Items[I]).ClassDef <> nil then
        StaticVars(TGenericInstance(AInstances.Items[I]).ClassDef.Fields, '.weak');
  if ARecInstances <> nil then
    for I := 0 to ARecInstances.Count - 1 do
      if TGenericRecordInstance(ARecInstances.Items[I]).RecordDef <> nil then
        StaticVars(TGenericRecordInstance(ARecInstances.Items[I]).RecordDef.Fields, '.weak');
end;

{ The directive for one element of a constant array, from the name of the
  element's type. }
function TDataWriter.ElemDirective(const AElemType: string): string;
var
  T: TTypeDesc;
  Size: Int;
  IsReal: Boolean;
begin
  IsReal := False;
  T := nil;
  if FProgSym <> nil then
    T := FProgSym.FindType(AElemType);
  if T = nil then
    raise EDataError.Create('a constant array of ' + AElemType + ', a type not found');
  if T.Kind = tyDouble then
  begin
    IsReal := True;
    Size := 8;
  end
  else if T.Kind = tySingle then
  begin
    IsReal := True;
    Size := 4;
  end
  else
  begin
    Size := T.RawSize();
    if not ((Size = 1) or (Size = 2) or (Size = 4) or (Size = 8)) then
      Size := 4;
  end;
  case Size of
    1:
      Result := '.byte';
    2:
      Result := '.word';
    8:
      if IsReal then
        Result := '.double'
      else
        Result := '.quad';
  else
    if IsReal then
      Result := '.float'
    else
      Result := '.long';
  end;
end;

{ One constant that needs storage: the bytes of a large set, or the
  elements of an array. }
procedure TDataWriter.ConstArray(const ALabel: string; AConst: TConstDecl; AGlobal: Boolean);
var
  J: Int;
  B, Dir: string;
begin
  B := '';
  if AGlobal then
    B := '.globl';
  if not Open('data', ALabel, 8, B) then
    Exit;
  if (AConst.ConstSetBytes <> nil) and (AConst.ConstSetBytes.Count > 0) then
  begin
    for J := 0 to AConst.ConstSetBytes.Count - 1 do
      Emit('.byte ' + AConst.ConstSetBytes.Strings[J]);
    Exit;
  end;
  if SameText(AConst.ArrayElemType, 'string') then
  begin
    for J := 0 to AConst.ArrayElements.Count - 1 do
      Quad(StrRef(AConst.ArrayElements.Strings[J]));
    Exit;
  end;
  Dir := ElemDirective(AConst.ArrayElemType);
  for J := 0 to AConst.ArrayElements.Count - 1 do
    Emit(Dir + ' ' + AConst.ArrayElements.Strings[J]);
end;

function NeedsStorage(AConst: TConstDecl): Boolean;
begin
  Result := ((AConst.ConstSetBytes <> nil) and (AConst.ConstSetBytes.Count > 0)) or
    (AConst.IsArrayConst and (AConst.ArrayElements <> nil) and (AConst.ArrayElements.Count > 0));
end;

function ConstLabel(AConst: TConstDecl): string;
begin
  if (AConst.ConstSetBytes <> nil) and (AConst.ConstSetBytes.Count > 0) then
  begin
    if AConst.ResolvedSetEmitName <> '' then
      Exit(CodegenMangle(AConst.ResolvedSetEmitName));
  end
  else if AConst.ResolvedEmitName <> '' then
    Exit(CodegenMangle(AConst.ResolvedEmitName));
  Result := AConst.Name;
end;

{ The constants of a routine's body and of the routines nested in it. }
procedure TDataWriter.BodyConsts(ABody: TBlock);
var
  N: Int;
  CD: TConstDecl;
begin
  if ABody = nil then
    Exit;
  for N := 0 to ABody.ConstDecls.Count - 1 do
  begin
    CD := TConstDecl(ABody.ConstDecls.Items[N]);
    if NeedsStorage(CD) then
      ConstArray(ConstLabel(CD), CD, False);
  end;
  for N := 0 to ABody.ProcDecls.Count - 1 do
    BodyConsts(TMethodDecl(ABody.ProcDecls.Items[N]).Body);
end;

procedure TDataWriter.MemberConsts(AConsts: TObjectList; const AType: string);
var
  J: Int;
  CD: TConstDecl;
begin
  if AConsts = nil then
    Exit;
  for J := 0 to AConsts.Count - 1 do
  begin
    CD := TConstDecl(AConsts.Items[J]);
    if CD.IsArrayConst and (CD.ArrayElements <> nil) and (CD.ArrayElements.Count > 0) then
      ConstArray(AType + '_' + CD.Name, CD, True);
  end;
end;

{ The constants of one block that need storage, and the variables its
  classes and records declare for themselves. }
procedure TDataWriter.BlockConsts(ABlock: TBlock);
var
  I, J: Int;
  CD: TConstDecl;
  TD: TTypeDecl;
begin
  if ABlock = nil then
    Exit;
  for I := 0 to ABlock.ConstDecls.Count - 1 do
  begin
    CD := TConstDecl(ABlock.ConstDecls.Items[I]);
    if NeedsStorage(CD) then
      ConstArray(ConstLabel(CD), CD, CD.IsExportedConst);
  end;
  for I := 0 to ABlock.ProcDecls.Count - 1 do
    BodyConsts(TMethodDecl(ABlock.ProcDecls.Items[I]).Body);
  for I := 0 to ABlock.TypeDecls.Count - 1 do
  begin
    TD := TTypeDecl(ABlock.TypeDecls.Items[I]);
    if TD.Def is TClassTypeDef then
      StaticVars(TClassTypeDef(TD.Def).Fields, '.globl')
    else if TD.Def is TRecordTypeDef then
      StaticVars(TRecordTypeDef(TD.Def).Fields, '.globl');
  end;
  for I := 0 to ABlock.TypeDecls.Count - 1 do
  begin
    TD := TTypeDecl(ABlock.TypeDecls.Items[I]);
    if TD.Def is TRecordTypeDef then
      MemberConsts(TRecordTypeDef(TD.Def).ConstDecls, TD.Name);
    if not (TD.Def is TClassTypeDef) then
      Continue;
    MemberConsts(TClassTypeDef(TD.Def).ConstDecls, TD.Name);
    for J := 0 to TClassTypeDef(TD.Def).Methods.Count - 1 do
      BodyConsts(TMethodDecl(TClassTypeDef(TD.Def).Methods.Items[J]).Body);
  end;
end;

procedure TDataWriter.SkipSystem();
begin
  FSysDone := True;
end;

procedure TDataWriter.AddUnit(AUnit: TUnit);
var
  Own, None: TObjectList;
  Sym: TSymbolTable;
begin
  FUnit := AUnit.Name;
  BlockVars(AUnit.IntfBlock, nil);
  BlockVars(AUnit.ImplBlock, nil);
  BlockConsts(AUnit.IntfBlock);
  BlockConsts(AUnit.ImplBlock);
  GenericStatics(AUnit.GenericInstances, AUnit.GenericRecordInstances);
  Sym := AUnit.SymbolTable;
  if Sym = nil then
    Sym := FProgSym;
  Own := OwnInstances(AUnit.GenericInstances);
  None := TObjectList.Create(False);
  try
    ClassSection(AUnit.IntfBlock.TypeDecls, Own, Sym);
    ClassSection(AUnit.ImplBlock.TypeDecls, None, Sym);
    InterfaceSection(AUnit.IntfBlock.TypeDecls, Own, AUnit.GenericIntfInstances, Sym);
    InterfaceSection(AUnit.ImplBlock.TypeDecls, None, None, Sym);
  finally
    None.Free();
    Own.Free();
  end;
end;

procedure TDataWriter.AddProgram(AProg: TProgram);
var
  Own: TObjectList;
  Clash: TStringList;
  I, J, K: Int;
  VD: TVarDecl;
  D: TMethodDecl;
begin
  FUnit := AProg.Name;
  { a variable named like one of the program's routines }
  Clash := TStringList.Create();
  try
    for I := 0 to AProg.Block.Decls.Count - 1 do
    begin
      VD := TVarDecl(AProg.Block.Decls.Items[I]);
      for J := 0 to VD.Names.Count - 1 do
        for K := 0 to AProg.Block.ProcDecls.Count - 1 do
        begin
          D := TMethodDecl(AProg.Block.ProcDecls.Items[K]);
          if (D.OwnerTypeName = '') and SameText(D.Name, VD.Names.Strings[J]) then
          begin
            Clash.Add(VD.Names.Strings[J]);
            Break;
          end;
        end;
    end;
    BlockVars(AProg.Block, Clash);
  finally
    Clash.Free();
  end;
  BlockConsts(AProg.Block);
  GenericStatics(AProg.GenericInstances, AProg.GenericRecordInstances);
  Own := OwnInstances(AProg.GenericInstances);
  try
    ClassSection(AProg.Block.TypeDecls, Own, AProg.SymbolTable);
    InterfaceSection(AProg.Block.TypeDecls, Own, AProg.GenericIntfInstances, AProg.SymbolTable);
  finally
    Own.Free();
  end;
end;

end.
