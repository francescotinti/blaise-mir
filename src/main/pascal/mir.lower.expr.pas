{ blaise-mir — lowering: expressions. }
unit mir.lower.expr;

{ Expressions: fields, array elements, operators, strings. }

interface

uses
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen, blaise.codegen.arcshapes,
  mir.types, mir.instr, mir.build, mir.lower.base, mir.lower.calls;

type
  TLowerExpr = class(TLowerCalls)
  protected
    function LowerFieldAccess(AExpr: TFieldAccessExpr): TMirOperand;
    function LowerCompare(AExpr: TBinaryExpr): TMirOperand;
    function LowerShortCircuit(AExpr: TBinaryExpr): TMirOperand;
    function LowerDivision(AExpr: TBinaryExpr; L, R: TMirOperand): TMirOperand;
    function LowerBinary(AExpr: TBinaryExpr): TMirOperand;
    function StringOperand(AExpr: TASTExpr): TMirOperand; override;
    function LowerConcat(AExpr: TBinaryExpr): TMirOperand;
    function LowerSubscript(AExpr: TStringSubscriptExpr): TMirOperand;
    function LowerAddrOf(AExpr: TAddrOfExpr): TMirOperand;
    function LowerIn(AExpr: TBinaryExpr): TMirOperand;
    function LowerExpr(AExpr: TASTExpr): TMirOperand; override;
    function LowerInt(AExpr: TASTExpr; const AWhat: string): TMirOperand; override;
    function LowerFloat(AExpr: TASTExpr; const AWhat: string): TMirOperand; override;
    function LowerValueOf(AExpr: TASTExpr; ADest: TTypeDesc): TMirOperand; override;
    function LowerFloatBinary(AExpr: TBinaryExpr): TMirOperand;
    function LowerSingle(AExpr: TASTExpr; const AWhat: string): TMirOperand;
    function LowerSingleBinary(AExpr: TBinaryExpr): TMirOperand;
    function LowerCondition(AExpr: TASTExpr): TMirOperand;
    function IsFieldPlace(AExpr: TASTExpr): Boolean; override;
    function LowerBigSet(AExpr: TASTExpr; AType: TTypeDesc = nil): TMirOperand;
    function ArrayStorage(AExpr: TASTExpr; out AArr: TTypeDesc): TMirOperand; override;
    function LowerSetLiteral(ALit: TArrayLiteralExpr): TMirOperand;
    function ElemAddr(AStorage: TMirOperand; AArr: TTypeDesc; AIdx: TMirOperand): TMirOperand; override;
    function CharAt(AStr, AIdx: TMirOperand): TMirOperand;
    function OpenArrayVar(AExpr: TASTExpr): TLocal; override;
    function LowerDynLiteral(ALit: TArrayLiteralExpr): TMirOperand; override;
    function IsGlobalPlace(AExpr: TASTExpr): Boolean; override;
    function IsThreadPlace(AExpr: TASTExpr): Boolean; override;
    function FieldPlace(AExpr: TASTExpr; const AWhat: string; out AField: TFieldInfo; AIndexed: Boolean = False): TMirOperand; override;
  end;

implementation


function TLowerExpr.LowerFieldAccess(AExpr: TFieldAccessExpr): TMirOperand;
var
  Index: TObjectList;
  Recv, Idx: TMirOperand;
  RecvType, FT: TTypeDesc;
  Base, ArrField: TFieldInfo;
  RecMark: Int;
  Pin: Boolean;
  PinKind: TMirArcKind;
begin
  Result := nil;
  FCallOwned := False;
  if AExpr.IsConstructorCall then
    Exit(LowerConstruct(AExpr.ResolvedType, TMethodDecl(AExpr.ResolvedMethod), FNoArgs,
      AExpr.FieldName, nil, AExpr.Line));
  if AExpr.IsArrayAccess and (AExpr.PropIndexExpr <> nil) and (AExpr.PropRead = nil) and
     (AExpr.FieldInfo <> nil) and (AExpr.LoweredSubscript = nil) and (not AExpr.IsCharAccess) and
     (not AExpr.IsMethodCall) and (not AExpr.IsConstant) then
  begin
    { Obj.Arr[I]: an element of an array that is a field }
    if not QuietIndex(AExpr.PropIndexExpr) then
    begin
      { an index that runs code comes first and the array is reached after
        it, as upstream has it: the code may have replaced the array }
      Idx := LowerInt(AExpr.PropIndexExpr, 'array index');
      if FOwned then
        Unsupported('array index that owns what it returns');
      Recv := FieldPlace(AExpr, 'array', ArrField, True);
      if (ArrField.TypeDesc = nil) or not (ArrField.TypeDesc.Kind in [tyDynArray, tyStaticArray]) or
         (ElemTypeOf(ArrField.TypeDesc) = nil) then
        Unsupported('subscript of something that is not an array');
      Exit(LoadAt(ElemAddr(Recv, ArrField.TypeDesc, Idx), ElemTypeOf(ArrField.TypeDesc),
        'array element'));
    end;
    Recv := FieldPlace(AExpr, 'array', ArrField, True);
    if (ArrField.TypeDesc = nil) or not (ArrField.TypeDesc.Kind in [tyDynArray, tyStaticArray]) or
       (ElemTypeOf(ArrField.TypeDesc) = nil) then
      Unsupported('subscript of something that is not an array');
    Exit(LoadAt(ElemAddr(Recv, ArrField.TypeDesc,
      LowerInt(AExpr.PropIndexExpr, 'array index')), ElemTypeOf(ArrField.TypeDesc),
      'array element'));
  end;
  if AExpr.IsCharAccess and (AExpr.PropIndexExpr <> nil) and (AExpr.FieldInfo <> nil) and
     (AExpr.PropRead = nil) and (AExpr.LoweredSubscript = nil) and (not AExpr.IsGlobal) and
     (AExpr.FieldInfo.TypeDesc <> nil) and (AExpr.FieldInfo.TypeDesc.Kind = tyString) then
  begin
    { Obj.Text[I]: the field's string, borrowed, then the index.  Upstream
      reads the string first even when the index runs code, and keeps no
      reference to it meanwhile; so here. }
    Base := nil;
    if AExpr.IsImplicitSelf then
      Base := AExpr.ImplicitBaseInfo;
    Recv := LowerReceiver(AExpr.RecordName, AExpr.Base, Base, RecvType);
    if (not FRecvRecord) and not PlaceHolds(RecvType, AExpr.IsClassAccess) then
      Unsupported('field ' + AExpr.FieldName + ' of a value that is not a class instance or a plain record');
    { an object a call returned is never given back here: upstream reads
      the field off it and lets it go unreleased (Make().Text[I] loses the
      object), and so does this }
    FOwned := False;
    Recv := LoadAt(FieldAddr(Recv, AExpr.FieldInfo), AExpr.FieldInfo.TypeDesc, 'field');
    Result := CharAt(Recv, LowerInt(AExpr.PropIndexExpr, 'string index'));
    FCallOwned := False;
    Exit;
  end;
  if AExpr.IsGlobal and (AExpr.PropRead <> nil) and (AExpr.PropReadDecl <> nil) and
     (not AExpr.IsImplicitSelf) and (AExpr.Base = nil) and (not AExpr.IsCharAccess) and
     (not AExpr.IsArrayAccess) and (AExpr.LoweredSubscript = nil) and
     (not AExpr.IsMethodCall) and (AExpr.PropOwnerDesc <> nil) then
  begin
    { a property of the object a module-level variable holds: its getter,
      with the index when it takes one }
    Index := TObjectList.Create(False);
    try
      if AExpr.PropIndexExpr <> nil then
        Index.Add(AExpr.PropIndexExpr);
      Result := LowerMemberCall(AExpr.RecordName, nil, nil, TMethodDecl(AExpr.PropReadDecl),
        Index, AExpr.FieldName, AExpr.PropOwnerDesc, True);
    finally
      Index.Free();
    end;
    Exit;
  end;
  { with a base written out, the base says where the object is, whatever
    the first name of the chain is }
  if AExpr.IsGlobal and (AExpr.Base = nil) and (not AExpr.IsClassNameAccess) and
     (not AExpr.IsClassVarRead) and
     (AExpr.IsMethodCall or (AExpr.PropRead <> nil) or
     (AExpr.FieldInfo = nil) or AExpr.IsImplicitSelf) then
    Unsupported('member ' + AExpr.FieldName + ' of the global variable ' + AExpr.RecordName);
  if (AExpr.PropIndexExpr <> nil) and
     ((AExpr.PropRead = nil) or (AExpr.PropReadDecl = nil) or AExpr.IsCharAccess or
      AExpr.IsArrayAccess or (AExpr.LoweredSubscript <> nil)) then
    Unsupported('indexed member that is not a property with a getter');
  if AExpr.IsInterfaceCall then
  begin
    if AExpr.PropIndexExpr <> nil then
      Unsupported('indexed interface property');
    if AExpr.IsImplicitSelf and (AExpr.ImplicitBaseInfo = nil) then
      Unsupported('interface call on a field');
    if AExpr.IsImplicitSelf then
      Exit(LowerIntfCall(AExpr.RecordName, AExpr.Base, AExpr.IsGlobal or AExpr.IsVarParam,
        AExpr.ResolvedClassType, AExpr.FieldName, nil, AExpr.ResolvedType,
        AExpr.ImplicitBaseInfo));
    Exit(LowerIntfCall(AExpr.RecordName, AExpr.Base, AExpr.IsGlobal or AExpr.IsVarParam,
      AExpr.ResolvedClassType, AExpr.FieldName, nil, AExpr.ResolvedType));
  end;
  if AExpr.IsClassVarRead and (AExpr.ClassVarEmitName <> '') and (AExpr.ResolvedType <> nil) and
     (FEnv <> nil) and FEnv.HasSymbol(AExpr.ClassVarEmitName) then
    { a static variable is a global under the label the semantic pass gave }
  begin
    if AExpr.IsWeakRef then
      Unsupported('[Weak] static variable');
    Exit(LoadAt(B.R(B.SymAddr(AExpr.ClassVarEmitName), mtPtr), AExpr.ResolvedType,
      'static variable'));
  end;
  if AExpr.IsClassNameAccess and (AExpr.ResolvedType <> nil) and
     (AExpr.ResolvedType.Kind = tyString) and
     ((not AExpr.IsGlobal) or ((AExpr.Base = nil) and not AExpr.IsImplicitSelf)) then
  begin
    { Obj.ClassName: the object's vtable, its type information, and the
      name kept 16 bytes in: an immortal string }
    Base := nil;
    if AExpr.IsImplicitSelf then
      Base := AExpr.ImplicitBaseInfo;
    { of the object a module-level variable holds, too }
    Recv := LowerReceiver(AExpr.RecordName, AExpr.Base, Base, RecvType,
      GlobalKind(AExpr.IsGlobal, True));
    if (RecvType <> nil) and (RecvType.Kind <> tyClass) then
      Unsupported('ClassName of something that is not an object');
    if FOwned then
      HoldForStatement(Recv, RecvType);
    Recv := B.R(B.Load(mtPtr, Recv), mtPtr);
    Recv := B.R(B.Load(mtPtr, Recv), mtPtr);
    Result := B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, Recv, B.Imm(16, mtPtr)), mtPtr)), mtPtr);
    FCallOwned := False;
    Exit;
  end;
  if AExpr.IsClassNameAccess or AExpr.IsClassTypeAccess or AExpr.IsClassVarRead or
     AExpr.IsStaticPropGet then
    Unsupported('class-level member');
  if (AExpr.LoweredSubscript <> nil) or AExpr.IsBuiltinToString or AExpr.IsCharAccess or
     AExpr.IsArrayAccess or (AExpr.ConstArraySymbol <> '') then
    Unsupported('member access ' + AExpr.FieldName + ' of a kind not covered');
  if AExpr.IsConstant then
  begin
    if KindOf(AExpr.ResolvedType) = vkBool then
      Exit(B.Imm(AExpr.ConstValue, mtI8));
    if KindOf(AExpr.ResolvedType) = vkInt then
      Exit(B.Imm(AExpr.ConstValue, mtI64));
    Unsupported('constant ' + AExpr.FieldName);
  end;
  Base := nil;
  if AExpr.IsImplicitSelf then
    Base := AExpr.ImplicitBaseInfo;
  if AExpr.IsMethodCall then
    Exit(LowerMemberCall(AExpr.RecordName, AExpr.Base, Base,
      TMethodDecl(AExpr.ResolvedMethod), FNoArgs, AExpr.FieldName));
  if (AExpr.PropRead <> nil) and (AExpr.PropIndexExpr <> nil) then
  begin
    { List.Items[I] is the getter called with the index }
    Index := TObjectList.Create(False);
    try
      Index.Add(AExpr.PropIndexExpr);
      FGetterCall := True;
      Result := LowerMemberCall(AExpr.RecordName, AExpr.Base, Base,
        TMethodDecl(AExpr.PropReadDecl), Index, AExpr.FieldName);
    finally
      Index.Free();
    end;
    Exit;
  end;
  if (AExpr.PropRead <> nil) and (AExpr.PropReadDecl = nil) and
     (AExpr.PropRead.ReadMethod <> '') and (AExpr.PropOwnerDesc <> nil) and
     (AExpr.PropOwnerDesc.Kind = tyClass) and (AExpr.FieldInfo = nil) and (not AExpr.IsGlobal) then
    Exit(LowerGetterByName(AExpr.RecordName, AExpr.Base, Base, AExpr.PropOwnerDesc,
      AExpr.PropRead.ReadMethod, AExpr.PropAccessorVSlot, AExpr.ResolvedType));
  if AExpr.PropRead <> nil then
  begin
    { upstream goes by the slot the semantic pass found for the accessor,
      not by the declaration: with none found (the class is declared in a
      unit this one does not use) a virtual getter is called by its symbol }
    FGetterStatic := (AExpr.PropReadDecl <> nil) and (AExpr.PropAccessorVSlot < 0) and
      (TMethodDecl(AExpr.PropReadDecl).VTableSlot >= 0);
    FGetterCall := True;
    Exit(LowerMemberCall(AExpr.RecordName, AExpr.Base, Base,
      TMethodDecl(AExpr.PropReadDecl), FNoArgs, AExpr.FieldName));
  end;
  if AExpr.FieldInfo = nil then
    Unsupported('member ' + AExpr.FieldName + ' that is not a field');
  if AExpr.IsCharAccess or AExpr.IsArrayAccess or
     (AExpr.PropIndexExpr <> nil) or (AExpr.LoweredSubscript <> nil) then
    Unsupported('field ' + AExpr.FieldName + ' reached in a way not covered');
  RecMark := FRecLive.Count;
  Recv := LowerReceiver(AExpr.RecordName, AExpr.Base, Base, RecvType,
    GlobalKind(AExpr.IsGlobal, AExpr.IsClassAccess));
  { an object and a record are both an address the field is offset from }
  if (not FRecvRecord) and not PlaceHolds(RecvType, AExpr.IsClassAccess) then
    Unsupported('field ' + AExpr.FieldName + ' of a value that is not a class instance or a plain record');
  FT := AExpr.FieldInfo.TypeDesc;
  if (AExpr.Base <> nil) and (FRecLive.Count = RecMark + 1) and
     (AExpr.Base.ResolvedType <> nil) and (AExpr.Base.ResolvedType.Kind = tyRecord) and
     (((AExpr.Base is TFuncCallExpr) and (TFuncCallExpr(AExpr.Base).ResolvedDecl <> nil) and
       (not TFuncCallExpr(AExpr.Base).IsTypeCast)) or
      ((AExpr.Base is TMethodCallExpr) and (TMethodCallExpr(AExpr.Base).ResolvedMethod <> nil))) and
     (FT <> nil) and (not AExpr.FieldInfo.IsWeak) and (not AExpr.FieldInfo.IsUnretained) and
     (FT.IsString() or (FT.Kind in [tyClass, tyDynArray]) or
      ((not IsManaged(FT)) and (KindOf(FT) in [vkInt, vkBool]))) then
  begin
    { a field of the record a call returned, as upstream reads it
      (EmitRecCallBufFieldReadCleanup): the value is taken, with a reference
      of its own when it is counted; the record gives up what it holds at
      once; and that reference is given back when the statement ends. }
    Result := LoadAt(FieldAddr(Recv, AExpr.FieldInfo), FT, 'field');
    Pin := FT.IsString() or (FT.Kind in [tyClass, tyDynArray]);
    if Pin then
    begin
      if FT.IsString() then
        PinKind := akString
      else if FT.Kind = tyClass then
        PinKind := akClass
      else
        PinKind := akDynArray;
      B.Retain(PinKind, Dup(Result));
    end;
    DropRecordTemp(FRecLive.Strings[RecMark]);
    FRecLive.Delete(RecMark);
    if Pin then
      HoldKindForStatement(Dup(Result), PinKind);
    FCallOwned := False;
    FOwned := False;
    Exit;
  end;
  if FOwned then
    HoldForStatement(Recv, RecvType);
  Result := LoadAt(FieldAddr(Recv, AExpr.FieldInfo), AExpr.FieldInfo.TypeDesc, 'field');
  { the field's value is borrowed, whoever owns the object }
  FCallOwned := False;
end;

{ A comparison is made at 64 bits when either operand is 64 bits wide, with
  a narrow operand brought to its own type first; otherwise it looks at the
  low 32 bits of both.  It is unsigned when either operand is. }
function TLowerExpr.LowerCompare(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
  LT, RT: TTypeDesc;
  Cond: TMirCond;
  Unsigned: Boolean;
  Mark: Int;
  IV: TLocal;
  WObj, WTab: Int;
  WHeld: Boolean;
  CmpField: TFieldInfo;
begin
  LT := AExpr.Left.ResolvedType;
  RT := AExpr.Right.ResolvedType;
  if (AExpr.Op in [boEQ, boNE]) and
     ((IsRefProc(LT) and (AExpr.Right is TNilLiteral)) or
      (IsRefProc(RT) and (AExpr.Left is TNilLiteral))) then
  begin
    { a closure against nil: its first word, the routine }
    if AExpr.Right is TNilLiteral then
      L := ClosurePlace(AExpr.Left, 'closure compared')
    else
      L := ClosurePlace(AExpr.Right, 'closure compared');
    if FOwned then
      Unsupported('closure from a call compared with nil');
    if AExpr.Op = boEQ then
      Cond := mcEq
    else
      Cond := mcNe;
    FOwned := False;
    Exit(B.R(B.Compare(moICmp, Cond, B.R(B.Load(mtPtr, L), mtPtr), B.Imm(0, mtPtr)), mtI8));
  end;
  if (AExpr.Op in [boEQ, boNE]) and
     ((IsMethodPtr(LT) and (AExpr.Right is TNilLiteral) and (AExpr.Left is TFieldAccessExpr)) or
      (IsMethodPtr(RT) and (AExpr.Left is TNilLiteral) and (AExpr.Right is TFieldAccessExpr))) then
  begin
    { a 'procedure of object' field against nil: its first word, the
      routine, as upstream reads it }
    if AExpr.Right is TNilLiteral then
      L := FieldPlace(AExpr.Left, 'closure compared', CmpField)
    else
      L := FieldPlace(AExpr.Right, 'closure compared', CmpField);
    if AExpr.Op = boEQ then
      Cond := mcEq
    else
      Cond := mcNe;
    FOwned := False;
    Exit(B.R(B.Compare(moICmp, Cond, B.R(B.Load(mtPtr, L), mtPtr), B.Imm(0, mtPtr)), mtI8));
  end;
  if (AExpr.Op in [boEQ, boNE]) and IsRefProc(LT) and IsRefProc(RT) and
     (((AExpr.Left is TDerefExpr) and (AExpr.Right is TIdentExpr)) or
      ((AExpr.Left is TIdentExpr) and (AExpr.Right is TDerefExpr))) then
  begin
    { P^ = Value for closures: upstream compares where the two are kept,
      not what they hold (so a list never finds a closure by IndexOf).
      Followed as it is. }
    L := ClosurePlace(AExpr.Left, 'closure compared');
    R := ClosurePlace(AExpr.Right, 'closure compared');
    if AExpr.Op = boEQ then
      Cond := mcEq
    else
      Cond := mcNe;
    FOwned := False;
    Exit(B.R(B.Compare(moICmp, Cond, L, R), mtI8));
  end;
  if (AExpr.Op in [boEQ, boNE]) and
     ((IsIntf(LT) and ((AExpr.Right is TNilLiteral) or IsIntf(RT))) or
      (IsIntf(RT) and (AExpr.Left is TNilLiteral))) then
  begin
    { interfaces are compared by their first word, the object; nil is no
      object.  What a call returned is kept until the statement or the
      condition is over (upstream: the statement), the left side first.
      A weak field's first word is read as any other's. }
    FWeakIntfOk := True;
    try
      if AExpr.Left is TNilLiteral then
        L := B.Imm(0, mtPtr)
      else
        L := IntfObject(AExpr.Left, 'interface compared');
      if AExpr.Right is TNilLiteral then
        R := B.Imm(0, mtPtr)
      else
        R := IntfObject(AExpr.Right, 'interface compared');
    finally
      FWeakIntfOk := False;
    end;
    if AExpr.Op = boEQ then
      Cond := mcEq
    else
      Cond := mcNe;
    FOwned := False;
    Exit(B.R(B.Compare(moICmp, Cond, L, R), mtI8));
  end;
  if ((LT <> nil) and LT.IsFloat()) or ((RT <> nil) and RT.IsFloat()) then
  begin
    { as floats, an integer side converted }
    L := LowerFloat(AExpr.Left, 'float comparison');
    R := LowerFloat(AExpr.Right, 'float comparison');
    case AExpr.Op of
      boEQ: Cond := mcEq;
      boNE: Cond := mcNe;
      boLT: Cond := mcSLt;
      boGT: Cond := mcSGt;
      boLE: Cond := mcSLe;
    else
      Cond := mcSGe;
    end;
    FOwned := False;
    Exit(B.R(B.Compare(moFCmp, Cond, L, R), mtI8));
  end;
  { a string that a call returned lives until the comparison is made }
  Mark := FHeld.Count;
  L := LowerExpr(AExpr.Left);
  if FOwned then
  begin
    if (LT = nil) or ((LT.Kind <> tyString) and (LT.Kind <> tyClass)) then
      Unsupported('comparison of a call''s managed result');
    HoldTemp(L, LT);
  end;
  R := LowerExpr(AExpr.Right);
  if FOwned then
  begin
    if (RT = nil) or ((RT.Kind <> tyString) and (RT.Kind <> tyClass)) or
       (FHeld.Count > Mark + 1) then
      Unsupported('comparison of a call''s managed result');
    HoldTemp(R, RT);
  end;
  if L.Typ <> R.Typ then
    Unsupported('comparison of operands of different kinds');
  if ((LT <> nil) and (LT.Kind = tyRecord)) or ((RT <> nil) and (RT.Kind = tyRecord)) then
    Unsupported('comparison of records');
  if (LT = nil) or (RT = nil) then
    Unsupported('comparison of untyped operands');
  if (LT.Kind = tyString) or (RT.Kind = tyString) then
  begin
    { by content; the runtime answers a Boolean }
    if LT.Kind <> RT.Kind then
      Unsupported('comparison of a string with something else');
    if not (AExpr.Op in [boEQ, boNE]) then
    begin
      { by content: the runtime answers below, at or above zero, as a
        32-bit integer }
      case AExpr.Op of
        boLT: Cond := mcSLt;
        boGT: Cond := mcSGt;
        boLE: Cond := mcSLe;
      else
        Cond := mcSGe;
      end;
      Result := B.R(B.Call('_StringCompare', mtI64, [L, R]), mtI64);
      DropTemps(Mark);
      Result := B.R(B.Compare(moICmp, Cond, Low32(Result), B.Imm(0, mtI32)), mtI8);
      Exit;
    end;
    Result := B.R(B.Call('_StringEquals', mtI8, [L, R]), mtI8);
    DropTemps(Mark);
    if AExpr.Op = boNE then
      Result := B.R(B.Binary(moXor, mtI8, Result, B.Imm(1, mtI8)), mtI8);
    Exit;
  end;
  Unsigned := IsUnsignedType(LT) or IsUnsignedType(RT) or
    (LT.Kind in [tyPointer, tyClass, tyInterface, tyString, tyDynArray, tyProcedural]);
  case AExpr.Op of
    boEQ: Cond := mcEq;
    boNE: Cond := mcNe;
    boLT: if Unsigned then Cond := mcULt else Cond := mcSLt;
    boGT: if Unsigned then Cond := mcUGt else Cond := mcSGt;
    boLE: if Unsigned then Cond := mcULe else Cond := mcSLe;
  else
    if Unsigned then Cond := mcUGe else Cond := mcSGe;
  end;
  if (L.Typ = mtPtr) and ((LT.Kind = tyMetaClass) or (RT.Kind = tyMetaClass)) then
  begin
    { upstream compares class references on their low halves }
    if not (AExpr.Op in [boEQ, boNE]) then
      Unsupported('ordering of class references');
    if L.IsReg then
      L := Low32(B.R(B.Convert(moBitcast, mtI64, L), mtI64))
    else
      L := B.Imm(WrapConst(L.Value, 4, False), mtI32);
    if R.IsReg then
      R := Low32(B.R(B.Convert(moBitcast, mtI64, R), mtI64))
    else
      R := B.Imm(WrapConst(R.Value, 4, False), mtI32);
  end;
  if L.Typ = mtI64 then
  begin
    if IsWideType(LT) or IsWideType(RT) then
    begin
      if IsNarrowInt(LT) then
        L := Narrow(L, LT);
      if R.IsReg and IsNarrowInt(RT) then
        R := Narrow(R, RT);
    end
    else
    begin
      L := Low32(L);
      R := Low32(R);
    end;
  end;
  Result := B.R(B.Compare(moICmp, Cond, L, R), mtI8);
  { an object a call returned for the comparison goes once it is made, the
    left one first }
  DropTemps(Mark);
end;

{ and / or between Booleans: the right operand is evaluated only when the
  left one does not already decide the result. }
function TLowerExpr.LowerShortCircuit(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
  Res: Int;
  More, Done: string;
begin
  L := LowerExpr(AExpr.Left);
  if L.Typ <> mtI8 then
    Unsupported('Boolean operator on a non-Boolean');
  Res := B.Copy(mtI8, L);
  More := NewLabel('rhs');
  Done := NewLabel('sc');
  if AExpr.Op = boAnd then
    Branch(B.R(Res, mtI8), More, Done)
  else
    Branch(B.R(Res, mtI8), Done, More);
  StartBlock(More);
  R := LowerExpr(AExpr.Right);
  if R.Typ <> mtI8 then
    Unsupported('Boolean operator on a non-Boolean');
  B.CopyTo(Res, mtI8, R);
  Jump(Done);
  StartBlock(Done);
  Result := B.R(Res, mtI8);
end;

{ div and mod: a zero divisor goes to the runtime, which raises EDivByZero or
  ends the program (ADR-0035) and does not return. }
function TLowerExpr.LowerDivision(AExpr: TBinaryExpr; L, R: TMirOperand): TMirOperand;
var
  Ok, Zero: string;
  Op: TMirOp;
  C: Int;
begin
  if R.IsReg or (R.Value = 0) then
  begin
    Ok := NewLabel('divok');
    Zero := NewLabel('divzero');
    C := B.Compare(moICmp, mcNe, Dup(R), B.Imm(0, mtI64));
    Branch(B.R(C, mtI8), Ok, Zero);
    StartBlock(Zero);
    B.Call('_DivByZero', mtVoid, []);
    B.Unreachable();
    FOpen := False;
    StartBlock(Ok);
  end;
  if IsUnsignedType(AExpr.ResolvedType) then
  begin
    if AExpr.Op = boDiv then Op := moUDiv else Op := moURem;
  end
  else
  begin
    if AExpr.Op = boDiv then Op := moSDiv else Op := moSRem;
  end;
  Result := B.R(B.Binary(Op, mtI64, L, R), mtI64);
end;

function TLowerExpr.LowerBinary(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
  Op: TMirOp;
  Narrow32: Boolean;
begin
  Result := nil;
  { an operator a record declares: the semantic pass has written the call
    to it, with the two sides as its arguments }
  if AExpr.LoweredCall <> nil then
    Exit(LowerExpr(AExpr.LoweredCall));
  if (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyDouble) and
     (AExpr.Op in [boAdd, boSub, boMul, boSlash, boMod]) then
    Exit(LowerFloatBinary(AExpr));
  if (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tySingle) and
     (AExpr.Op in [boAdd, boSub, boMul, boSlash, boMod]) then
    Exit(LowerSingleBinary(AExpr));
  if (AExpr.Left.ResolvedType <> nil) and (AExpr.Left.ResolvedType.Kind = tySet) then
  begin
    { sets of up to 64 members are masks: union, difference and
      intersection are the bit operations, equality the comparison of the
      two masks.  Inclusion is left to upstream. }
    if (KindOf(AExpr.Left.ResolvedType) <> vkInt) or (AExpr.Right.ResolvedType = nil) or
       (KindOf(AExpr.Right.ResolvedType) <> vkInt) or
       not (AExpr.Op in [boAdd, boSub, boMul, boEQ, boNE]) then
      Unsupported('operator on sets of a kind not covered');
    if AExpr.Op in [boEQ, boNE] then
      Exit(LowerCompare(AExpr));
    L := LowerInt(AExpr.Left, 'set');
    R := LowerInt(AExpr.Right, 'set');
    if AExpr.Op = boAdd then
      Exit(B.R(B.Binary(moOr, mtI64, L, R), mtI64));
    if AExpr.Op = boMul then
      Exit(B.R(B.Binary(moAnd, mtI64, L, R), mtI64));
    Exit(B.R(B.Binary(moAnd, mtI64, L,
      B.R(B.Binary(moXor, mtI64, R, B.Imm(-1, mtI64)), mtI64)), mtI64));
  end;
  if AExpr.Op in [boEQ, boNE, boLT, boGT, boLE, boGE] then
    Exit(LowerCompare(AExpr));
  if ((AExpr.Op = boAnd) or (AExpr.Op = boOr)) and
     ((AExpr.ResolvedType = nil) or (not AExpr.ResolvedType.IsNumeric())) then
    Exit(LowerShortCircuit(AExpr));
  if not (AExpr.Op in [boAdd, boSub, boMul, boDiv, boMod, boAnd, boOr, boXor,
                       boShl, boShr, boSar]) then
    Unsupported('binary operator ' + IntToStr(Ord(AExpr.Op)));
  L := LowerExpr(AExpr.Left);
  R := LowerExpr(AExpr.Right);
  if (L.Typ = mtI8) and (R.Typ = mtI8) and (AExpr.Op = boXor) then
    Exit(B.R(B.Binary(moXor, mtI8, L, R), mtI8));
  if (L.Typ = mtPtr) and (R.Typ = mtI64) and ((AExpr.Op = boAdd) or (AExpr.Op = boSub)) and
     (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind in [tyPointer, tyPChar]) and
     (AExpr.Left.ResolvedType <> nil) and (AExpr.Left.ResolvedType.Kind in [tyPointer, tyPChar]) then
  begin
    { a pointer moved by a count of bytes: the semantic pass has already
      scaled the step of a typed pointer }
    if R.IsReg then
      R := B.R(B.Convert(moBitcast, mtPtr, R), mtPtr)
    else
      R := B.Imm(R.Value, mtPtr);
    if AExpr.Op = boAdd then
      Exit(B.R(B.Binary(moAdd, mtPtr, L, R), mtPtr));
    Exit(B.R(B.Binary(moSub, mtPtr, L, R), mtPtr));
  end;
  if (L.Typ <> mtI64) or (R.Typ <> mtI64) or (KindOf(AExpr.ResolvedType) <> vkInt) then
    Unsupported('arithmetic on a non-integer');
  Narrow32 := Is32BitType(AExpr.ResolvedType);
  case AExpr.Op of
    boDiv, boMod:
      Result := LowerDivision(AExpr, L, R);
    boShl:
      begin
        Result := B.R(B.Binary(moShl, mtI64, L, R), mtI64);
        if Narrow32 then
          Result := Narrow(Result, AExpr.ResolvedType);
      end;
    boShr:
      begin
        { logical at the operand's width: a 32-bit value drops its sign
          extension first }
        if Narrow32 then
          L := B.R(B.Convert(moZExt, mtI64, Low32(L)), mtI64);
        Result := B.R(B.Binary(moLShr, mtI64, L, R), mtI64);
        if Narrow32 then
          Result := Narrow(Result, AExpr.ResolvedType);
      end;
    boSar:
      begin
        if Narrow32 then
          L := Narrow(L, AExpr.ResolvedType);
        Result := B.R(B.Binary(moAShr, mtI64, L, R), mtI64);
        if Narrow32 then
          Result := Narrow(Result, AExpr.ResolvedType);
      end;
  else
    case AExpr.Op of
      boAdd: Op := moAdd;
      boSub: Op := moSub;
      boMul: Op := moMul;
      boAnd: Op := moAnd;
      boOr:  Op := moOr;
    else
      Op := moXor;
    end;
    Result := B.R(B.Binary(Op, mtI64, L, R), mtI64);
  end;
end;

{ A string operand of a runtime routine.  One this routine owns is held
  until the routine returns. }
function TLowerExpr.StringOperand(AExpr: TASTExpr): TMirOperand;
begin
  if (AExpr.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> tyString) then
    Unsupported('string built-in on something that is not a string');
  Result := LowerExpr(AExpr);
  if Result.Typ <> mtPtr then
    Unsupported('string built-in on something that is not a string');
  if FOwned then
    HoldTemp(Result, AExpr.ResolvedType);
end;

function TLowerExpr.LowerConcat(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
  Mark: Int;
begin
  Mark := FHeld.Count;
  L := StringOperand(AExpr.Left);
  R := StringOperand(AExpr.Right);
  Result := B.R(B.Call('_StringConcat', mtPtr, [L, R]), mtPtr);
  DropTemps(Mark);
  Result := FreshString(Result.Reg);
end;

{ S[I]: the byte at I, as an integer.  The index is checked against the
  length the string keeps before its bytes; nil is the empty string, so
  every index fails on it.  Left to right, except that a string free of
  calls is read after an index that may run code and could reassign it.  A
  string the expression owns lives to the end of the statement, and so does
  a borrowed one while the index runs code. }
{ @X: where a plain variable, a field or an element of a dynamic array
  lives.  A local whose address is taken moves to the frame, as for a var
  argument.  Nothing counted has its address taken here: a write through
  the pointer would bypass the count. }
function TLowerExpr.LowerAddrOf(AExpr: TAddrOfExpr): TMirOperand;
var
  Uniq: Int;
  LFail, LOk, LChk: string;
  Inner: TASTExpr;
  Sub: TStringSubscriptExpr;
  Id: TIdentExpr;
  V: TLocal;
  Field: TFieldInfo;
  Arr: TTypeDesc;
  S, Idx: TMirOperand;
begin
  Inner := AExpr.Expr;
  if AExpr.ResolvedFreeRoutine <> nil then
  begin
    { the address of a routine: its symbol }
    if TMethodDecl(AExpr.ResolvedFreeRoutine).IsExternal or
       (TMethodDecl(AExpr.ResolvedFreeRoutine).EnclosingDecl <> nil) or
       (TMethodDecl(AExpr.ResolvedFreeRoutine).OwnerTypeName <> '') then
      Unsupported('address of a routine that is external, nested or a method');
    Exit(B.R(B.SymAddr(MirRoutineSymbol(TMethodDecl(AExpr.ResolvedFreeRoutine))), mtPtr));
  end;
  if (Inner is TStringSubscriptExpr) and (TStringSubscriptExpr(Inner).IndexExpr <> nil) and
     (TStringSubscriptExpr(Inner).StrExpr.ResolvedType <> nil) and
     (TStringSubscriptExpr(Inner).StrExpr.ResolvedType.Kind = tyString) and
     (TStringSubscriptExpr(Inner).StrExpr is TIdentExpr) then
  begin
    { where a character of a string variable is: the index, then the
      string made this variable's alone and put back in its place, then the
      check against its length, as upstream has them }
    Sub := TStringSubscriptExpr(Inner);
    Id := TIdentExpr(Sub.StrExpr);
    V := FindVar(Id.Name);
    if (V = nil) or Id.IsGlobal or Id.IsImplicitSelf or Id.IsImplicitSelfMethod or
       Id.IsConstant or (Id.QualifierUnit <> '') or V.IsOpen or
       (V.IsConst and not AExpr.BorrowedStr) or
       not (AExpr.BorrowedStr or (V.Slot <> '') or V.ByRef) then
      Unsupported('address of a character of something that is not a string variable');
    Idx := LowerInt(Sub.IndexExpr, 'string index');
    if FOwned then
      Unsupported('string index that owns what it returns');
    if AExpr.BorrowedStr then
    begin
      { a const parameter borrows the caller's reference: the address is
        taken in the string as it is, as upstream does since 68762431 }
      S := ReadVar(V);
      if not S.IsReg then
        Unsupported('address of a character of a constant');
      Uniq := S.Reg;
    end
    else
    begin
      S := AddrOf(V);
      Uniq := B.Call('_StringUnique', mtPtr, [B.R(B.Load(mtPtr, S), mtPtr)]);
      B.Store(mtPtr, B.R(Uniq, mtPtr), Dup(S));
    end;
    LFail := NewLabel('rngfail');
    LOk := NewLabel('rngok');
    LChk := NewLabel('rngchk');
    Branch(B.R(B.Compare(moICmp, mcEq, B.R(Uniq, mtPtr), B.Imm(0, mtPtr)), mtI8), LFail, LChk);
    StartBlock(LChk);
    Branch(B.R(B.Compare(moICmp, mcULt, Dup(Idx),
      B.R(B.Load(mtI64, B.R(B.Binary(moAdd, mtPtr, B.R(Uniq, mtPtr), B.Imm(-8, mtPtr)), mtPtr)),
        mtI64)), mtI8), LOk, LFail);
    StartBlock(LFail);
    B.CallList('_Raise_RangeError', mtVoid, FNoArgs);
    Jump(LOk);
    StartBlock(LOk);
    FOwned := False;
    if Idx.IsReg then
      Exit(B.R(B.Binary(moAdd, mtPtr, B.R(Uniq, mtPtr),
        B.R(B.Convert(moBitcast, mtPtr, Dup(Idx)), mtPtr)), mtPtr));
    Exit(B.R(B.Binary(moAdd, mtPtr, B.R(Uniq, mtPtr), B.Imm(Idx.Value, mtPtr)), mtPtr));
  end;
  if Inner is TStringSubscriptExpr then
  begin
    Sub := TStringSubscriptExpr(Inner);
    if (Sub.StrExpr.ResolvedType = nil) or (Sub.IndexExpr = nil) or
       not ((Sub.StrExpr.ResolvedType.Kind = tyDynArray) or
            ((Sub.StrExpr.ResolvedType.Kind = tyOpenArray) and IsIndexCheck(Sub.IndexExpr)) or
            IsPlainStaticArray(Sub.StrExpr.ResolvedType)) or
       (ElemTypeOf(Sub.StrExpr.ResolvedType) = nil) or
       IsManaged(ElemTypeOf(Sub.StrExpr.ResolvedType)) then
      Unsupported('address of an element of something that is not an array of plain values');
    if not QuietIndex(Sub.IndexExpr) then
      Unsupported('array index that may call');
    S := ArrayStorage(Sub.StrExpr, Arr);
    Idx := LowerInt(Sub.IndexExpr, 'array index');
    Exit(ElemAddr(S, Arr, Idx));
  end;
  if (Inner is TIdentExpr) and IsMethodPtr(Inner.ResolvedType) then
    { where the two words of a 'procedure of object' are kept }
    Exit(MethodPtrPlace(Inner));
  if (Inner is TIdentExpr) and (Inner.ResolvedType <> nil) and
     (Inner.ResolvedType.Kind = tyRecord) then
  begin
    { a record, which the routine already keeps in the frame or reaches
      through a pointer, or a module-level one: its address }
    Id := TIdentExpr(Inner);
    if IsGlobalPlace(Inner) then
    begin
      FOwned := False;
      Exit(GlobalAddr(Id.Name));
    end;
    V := FindVar(Id.Name);
    if (V = nil) or Id.IsGlobal or Id.IsImplicitSelf or Id.IsImplicitSelfMethod or
       Id.IsConstant or (Id.QualifierUnit <> '') or V.IsConst or (not V.ByRef) or
       (V.Slot <> '') then
      Unsupported('address of a record that is not a variable of this routine');
    Exit(B.R(V.Reg, mtPtr));
  end;
  if (Inner is TDerefExpr) and (TDerefExpr(Inner).Expr.ResolvedType <> nil) and
     (TDerefExpr(Inner).Expr.ResolvedType.Kind = tyPointer) then
  begin
    { the address of what a pointer points at: the pointer }
    Result := LowerExpr(TDerefExpr(Inner).Expr);
    if FOwned or (Result.Typ <> mtPtr) then
      Unsupported('address of something that is not a plain variable');
    Exit;
  end;
  if IsPlainStaticArray(Inner.ResolvedType) and
     ((Inner is TIdentExpr) or (Inner is TFieldAccessExpr)) then
  begin
    { a whole fixed array of plain values: where its elements start }
    Result := ArrayStorage(Inner, Arr);
    if (Arr = nil) or (Arr.Kind <> tyStaticArray) then
      Unsupported('address of something that is not a plain variable');
    FOwned := False;
    Exit;
  end;
  if (Inner is TFieldAccessExpr) and (Inner.ResolvedType <> nil) and
     (Inner.ResolvedType.Kind = tyRecord) and (TFieldAccessExpr(Inner).PropIndexExpr = nil) then
  begin
    { a record that is a field: where it is }
    Result := FieldPlace(Inner, 'address', Field);
    FOwned := False;
    Exit;
  end;
  if (Inner is TIdentExpr) and TIdentExpr(Inner).IsGlobal and TIdentExpr(Inner).IsThreadVar and
     (not TIdentExpr(Inner).IsMetaclassRef) and (TIdentExpr(Inner).QualifierUnit = '') and
     (Inner.ResolvedType <> nil) and (KindOf(Inner.ResolvedType) <> vkNone) and
     (not IsManaged(Inner.ResolvedType)) and (Inner.ResolvedType.Kind <> tyRecord) then
  begin
    { a thread variable of a plain value: its place in the running thread }
    FOwned := False;
    Exit(ThreadAddr(TIdentExpr(Inner).Name));
  end;
  if (Inner is TIdentExpr) and (Inner.ResolvedType <> nil) and
     (Inner.ResolvedType.Kind = tyString) then
  begin
    { a string variable of this routine: where its one word is kept.  What
      is stored through the address is the caller's affair, as upstream
      leaves it. }
    Id := TIdentExpr(Inner);
    V := FindVar(Id.Name);
    if (V = nil) or Id.IsGlobal or Id.IsImplicitSelf or Id.IsImplicitSelfMethod or
       Id.IsConstant or (Id.QualifierUnit <> '') or V.IsConst or V.ByRef or V.IsOpen or
       (V.Slot = '') then
      Unsupported('address of a string that is not a variable this routine keeps in its frame');
    FOwned := False;
    Exit(B.R(B.SlotAddr(V.Slot), mtPtr));
  end;
  if (Inner.ResolvedType = nil) or (KindOf(Inner.ResolvedType) = vkNone) or
     IsManaged(Inner.ResolvedType) or (Inner.ResolvedType.Kind = tyRecord) then
    Unsupported('address of something that is not a plain variable');
  if (Inner is TFieldAccessExpr) and (TFieldAccessExpr(Inner).PropIndexExpr <> nil) and
     (TFieldAccessExpr(Inner).PropRead = nil) and (TFieldAccessExpr(Inner).FieldInfo <> nil) and
     (not TFieldAccessExpr(Inner).IsCharAccess) then
  begin
    { an element of an array that is a field }
    if not QuietIndex(TFieldAccessExpr(Inner).PropIndexExpr) then
      Unsupported('array index that may call');
    S := FieldPlace(Inner, 'array', Field, True);
    if (Field.TypeDesc = nil) or
       not ((Field.TypeDesc.Kind = tyDynArray) or IsPlainStaticArray(Field.TypeDesc)) or
       (ElemTypeOf(Field.TypeDesc) = nil) or IsManaged(ElemTypeOf(Field.TypeDesc)) then
      Unsupported('address of an element of something that is not an array of plain values');
    Exit(ElemAddr(S, Field.TypeDesc,
      LowerInt(TFieldAccessExpr(Inner).PropIndexExpr, 'array index')));
  end;
  if IsFieldPlace(Inner) then
    Exit(FieldPlace(Inner, 'address', Field));
  if IsGlobalPlace(Inner) then
    Exit(GlobalAddr(TIdentExpr(Inner).Name));
  if not (Inner is TIdentExpr) then
    Unsupported('address of something that is not a plain variable');
  Id := TIdentExpr(Inner);
  V := FindVar(Id.Name);
  if (V = nil) or Id.IsGlobal or Id.IsImplicitSelf or Id.IsImplicitSelfMethod or
     Id.IsConstant or Id.IsMetaclassRef or (Id.QualifierUnit <> '') or V.IsConst then
    Unsupported('address of something that is not a plain variable');
  if V.ByRef then
    Result := B.R(V.Reg, mtPtr)
  else if V.Slot <> '' then
    Result := B.R(B.SlotAddr(V.Slot), mtPtr)
  else
  begin
    if (FAddrTaken = nil) or (FAddrTaken.IndexOf(LowerCase(Id.Name)) >= 0) then
      Unsupported('address of something that is not a plain variable');
    FAddrTaken.Add(LowerCase(Id.Name));
    raise EMirAddressTaken.Create(Id.Name);
  end;
end;

function TLowerExpr.LowerSubscript(AExpr: TStringSubscriptExpr): TMirOperand;
var
  OV: TLocal;
  S, Idx: TMirOperand;
  Len, Ch: Int;
  Fail, Check, Ok: string;
  Arr: TTypeDesc;
begin
  if (AExpr.StrExpr.ResolvedType <> nil) and (AExpr.IndexExpr <> nil) and
     (AExpr.StrExpr.ResolvedType.Kind in [tyDynArray, tyStaticArray]) then
  begin
    { an element of an array: the array, then the index and its check }
    if not QuietIndex(AExpr.IndexExpr) then
    begin
      { an index that runs code: first, and the array after it }
      Idx := LowerInt(AExpr.IndexExpr, 'array index');
      if FOwned then
        Unsupported('array index that owns what it returns');
      S := ArrayStorage(AExpr.StrExpr, Arr);
      Exit(LoadAt(ElemAddr(S, Arr, Idx), ElemTypeOf(Arr), 'array element'));
    end;
    S := ArrayStorage(AExpr.StrExpr, Arr);
    Idx := LowerInt(AExpr.IndexExpr, 'array index');
    Exit(LoadAt(ElemAddr(S, Arr, Idx), ElemTypeOf(Arr), 'array element'));
  end;
  if (AExpr.StrExpr.ResolvedType <> nil) and (AExpr.IndexExpr <> nil) and
     (AExpr.StrExpr.ResolvedType.Kind = tyOpenArray) then
  begin
    { an element of an open array: where the elements start, the index,
      its check against the last one, as upstream has them.  The element
      is the caller's, borrowed. }
    OV := OpenArrayVar(AExpr.StrExpr);
    if not QuietIndex(AExpr.IndexExpr) then
      Unsupported('array index that may call');
    if IsIndexCheck(AExpr.IndexExpr) then
    begin
      { the check the semantic pass asks for is the one made here: the
        index, unsigned, below the last one plus one }
      Idx := LowerInt(TASTExpr(TFuncCallExpr(AExpr.IndexExpr).Args.Items[0]), 'array index');
      Fail := NewLabel('rngfail');
      Ok := NewLabel('rngok');
      Len := B.Binary(moAdd, mtI64, B.R(OV.High, mtI64), B.Imm(1, mtI64));
      Branch(B.R(B.Compare(moICmp, mcULt, Dup(Idx), B.R(Len, mtI64)), mtI8), Ok, Fail);
      StartBlock(Fail);
      B.CallList('_Raise_RangeError', mtVoid, FNoArgs);
      Jump(Ok);
      StartBlock(Ok);
    end
    else
      Unsupported('open-array element read without its check');
    Arr := TOpenArrayTypeDesc(AExpr.StrExpr.ResolvedType).ElementType;
    Len := B.Binary(moMul, mtI64, Dup(Idx), B.Imm(Arr.RawSize(), mtI64));
    if IsRefProc(Arr) then
      { a closure is where its two words are }
      Exit(B.R(B.Binary(moAdd, mtPtr, B.R(OV.Reg, mtPtr),
        B.R(B.Convert(moBitcast, mtPtr, B.R(Len, mtI64)), mtPtr)), mtPtr));
    Exit(LoadAt(B.R(B.Binary(moAdd, mtPtr, B.R(OV.Reg, mtPtr),
      B.R(B.Convert(moBitcast, mtPtr, B.R(Len, mtI64)), mtPtr)), mtPtr), Arr, 'array element'));
  end;
  if (AExpr.StrExpr.ResolvedType <> nil) and (AExpr.IndexExpr <> nil) and
     (AExpr.StrExpr.ResolvedType.Kind = tyPChar) then
  begin
    { a byte at a raw pointer: nothing is checked }
    if ExprMayCall(AExpr.IndexExpr) then
      Unsupported('index of a PChar that may call');
    S := LowerExpr(AExpr.StrExpr);
    if FOwned or (S.Typ <> mtPtr) then
      Unsupported('subscript of a PChar that is not a plain pointer');
    Idx := LowerInt(AExpr.IndexExpr, 'PChar index');
    Ch := B.Load(mtI8, B.R(B.Binary(moAdd, mtPtr, S,
      B.R(B.Convert(moBitcast, mtPtr, Idx), mtPtr)), mtPtr));
    Exit(B.R(B.Convert(moZExt, mtI64, B.R(Ch, mtI8)), mtI64));
  end;
  if (AExpr.StrExpr.ResolvedType = nil) or (AExpr.StrExpr.ResolvedType.Kind <> tyString) or
     (AExpr.IndexExpr = nil) then
    Unsupported('subscript of something that is not a string');
  if ExprMayCall(AExpr.IndexExpr) and not ExprMayCall(AExpr.StrExpr) then
  begin
    Idx := LowerInt(AExpr.IndexExpr, 'string index');
    S := LowerExpr(AExpr.StrExpr);
    if S.Typ <> mtPtr then
      Unsupported('subscript of something that is not a string');
    { a string made here (S + 'z') lives until the statement ends, as on
      the other path; on this one upstream evaluates it after the index and
      never releases it (UPSTREAM.md) }
    if FOwned then
    begin
      HoldForStatement(S, AExpr.StrExpr.ResolvedType);
      FOwned := False;
    end;
  end
  else
  begin
    S := LowerExpr(AExpr.StrExpr);
    if S.Typ <> mtPtr then
      Unsupported('subscript of something that is not a string');
    if FOwned then
      HoldForStatement(S, AExpr.StrExpr.ResolvedType)
    else if ExprMayCall(AExpr.IndexExpr) then
    begin
      B.Retain(akString, Dup(S));
      HoldForStatement(S, AExpr.StrExpr.ResolvedType);
    end;
    Idx := LowerInt(AExpr.IndexExpr, 'string index');
  end;
  Result := CharAt(S, Idx);
end;

{ A list between brackets where a dynamic array is wanted.  The array is
  made with its elements cleared, so each store finds an empty place: a
  borrowed counted value gains a reference, an owned one moves in, a record
  a call returns is written by the call where it goes.  While the later
  elements are worked out the array is the frame's.  As upstream. }
function TLowerExpr.LowerDynLiteral(ALit: TArrayLiteralExpr): TMirOperand;
var
  Elem: TTypeDesc;
  Hook, Slot: string;
  I, Arr, Mark, Dst, Src, Size: Int;
  V: TASTExpr;
  Val: TMirOperand;
  Owned: Boolean;
begin
  if ALit.Elements.Count = 0 then
  begin
    FOwned := True;
    Exit(B.Imm(0, mtPtr));
  end;
  Elem := ElemTypeOf(ALit.ResolvedType);
  if (Elem = nil) or (Elem.Kind in [tyStaticArray, tyInterface, tySet]) or IsMethodPtr(Elem) or
     IsRefProc(Elem) or ((Elem.Kind <> tyRecord) and (KindOf(Elem) = vkNone)) then
    Unsupported('list written for a dynamic array with elements of a kind not covered');
  Hook := DynElemHook(Elem);
  if Hook = '?' then
    Unsupported('list written for a dynamic array of ' + Elem.Name);
  Size := Elem.RawSize();
  if Hook = '' then
    Arr := B.Call('_DynArraySetLength', mtPtr, [B.Imm(0, mtPtr),
      B.Imm(ALit.Elements.Count, mtI64), B.Imm(Size, mtI64)])
  else
    Arr := B.Call('_DynArraySetLengthM', mtPtr, [B.Imm(0, mtPtr),
      B.Imm(ALit.Elements.Count, mtI64), B.Imm(Size, mtI64), B.R(B.SymAddr(Hook), mtPtr)]);
  Mark := FHeld.Count;
  HoldTemp(B.R(Arr, mtPtr), ALit.ResolvedType);
  Slot := FHeld.Strings[Mark];
  for I := 0 to ALit.Elements.Count - 1 do
  begin
    V := TASTExpr(ALit.Elements.Items[I]);
    if Elem.Kind = tyRecord then
    begin
      if ((V is TFuncCallExpr) or (V is TMethodCallExpr)) and (V.ResolvedType = Elem) then
      begin
        Dst := B.Binary(moAdd, mtPtr, B.R(Arr, mtPtr), B.Imm(I * Size, mtPtr));
        FRecDestReg := Dst;
        Val := LowerExpr(V);
        if (FRecDestReg >= 0) or (Val = nil) or (not Val.IsReg) or (Val.Reg <> Dst) then
          Unsupported('list written for a dynamic array, with a record from a call that is not a plain call');
      end
      else
      begin
        Val := LowerExpr(V);
        if FOwned or (Val = nil) or (Val.Typ <> mtPtr) then
          Unsupported('list written for a dynamic array, with a record of a kind not covered');
        Src := B.Copy(mtPtr, Val);
        if not IsPlainRecord(Elem) then
          RetainFields(RecordFields(Elem), Src);
        Dst := B.Binary(moAdd, mtPtr, B.R(Arr, mtPtr), B.Imm(I * Size, mtPtr));
        B.Call('memcpy', mtVoid, [B.R(Dst, mtPtr), B.R(Src, mtPtr), B.Imm(Size, mtI64)]);
      end;
    end
    else
    begin
      Val := LowerValueOf(V, Elem);
      Owned := FOwned;
      Dst := B.Binary(moAdd, mtPtr, B.R(Arr, mtPtr), B.Imm(I * Size, mtPtr));
      StoreAt(B.R(Dst, mtPtr), Elem, Val, Owned, False, 'array element');
    end;
  end;
  if FHeld.Count <> Mark + 1 then
    Unsupported('list written for a dynamic array whose elements keep temporaries');
  { the array leaves the frame's hands for the one who asked for it }
  B.Store(mtPtr, B.Imm(0, mtPtr), B.R(B.SlotAddr(Slot), mtPtr));
  GiveBack(Slot, FHeldKinds[Mark]);
  FHeld.Delete(Mark);
  SetLength(FHeldKinds, Mark);
  FOwned := True;
  Result := B.R(Arr, mtPtr);
end;

{ The open-array parameter of this routine AExpr names. }
function TLowerExpr.OpenArrayVar(AExpr: TASTExpr): TLocal;
begin
  Result := nil;
  if (AExpr is TIdentExpr) and (not TIdentExpr(AExpr).IsGlobal) and
     (not TIdentExpr(AExpr).IsImplicitSelf) then
    Result := FindVar(TIdentExpr(AExpr).Name);
  if (Result = nil) or (not Result.IsOpen) then
    Unsupported('open array that is not a parameter of this routine');
end;

{ The byte of string AStr at AIdx, the index checked against the length the
  string keeps before its bytes; an empty string has none. }
function TLowerExpr.CharAt(AStr, AIdx: TMirOperand): TMirOperand;
var
  Fail, Check, Ok: string;
  Len, Ch: Int;
begin
  Fail := NewLabel('rngfail');
  Check := NewLabel('rngcheck');
  Ok := NewLabel('rngok');
  Branch(B.R(B.Compare(moICmp, mcNe, Dup(AStr), B.Imm(0, mtPtr)), mtI8), Check, Fail);
  StartBlock(Check);
  Len := B.Load(mtI64, B.R(B.Binary(moSub, mtPtr, Dup(AStr), B.Imm(8, mtPtr)), mtPtr));
  Branch(B.R(B.Compare(moICmp, mcULt, Dup(AIdx), B.R(Len, mtI64)), mtI8), Ok, Fail);
  StartBlock(Fail);
  B.CallList('_Raise_RangeError', mtVoid, FNoArgs);
  Jump(Ok);
  StartBlock(Ok);
  Ch := B.Load(mtI8, B.R(B.Binary(moAdd, mtPtr, Dup(AStr),
    B.R(B.Convert(moBitcast, mtPtr, Dup(AIdx)), mtPtr)), mtPtr));
  Result := B.R(B.Convert(moZExt, mtI64, B.R(Ch, mtI8)), mtI64);
end;

{ X in [A, B, C] with members known when compiling: the set is a mask and
  the test one of its bits.  An ordinal past the set's width, or negative,
  is not a member. }
{ [A, B, X]: the mask of the members known when compiling, and then the
  bit of each one computed when running, in the order written. }
function TLowerExpr.LowerSetLiteral(ALit: TArrayLiteralExpr): TMirOperand;
var
  Mask: Int64;
  I, Acc: Int;
  E: TASTExpr;
  Runtime: Boolean;
  O: TMirOperand;
begin
  Mask := 0;
  Runtime := False;
  for I := 0 to ALit.Elements.Count - 1 do
  begin
    E := TASTExpr(ALit.Elements.Items[I]);
    if E is TIntLiteral then
      Mask := Mask or (Int64(1) shl TIntLiteral(E).Value)
    else if (E is TIdentExpr) and TIdentExpr(E).IsConstant then
      Mask := Mask or (Int64(1) shl TIdentExpr(E).ConstValue)
    else
      Runtime := True;
  end;
  FOwned := False;
  if not Runtime then
    Exit(B.Imm(Mask, mtI64));
  Acc := B.Copy(mtI64, B.Imm(Mask, mtI64));
  for I := 0 to ALit.Elements.Count - 1 do
  begin
    E := TASTExpr(ALit.Elements.Items[I]);
    if (E is TIntLiteral) or ((E is TIdentExpr) and TIdentExpr(E).IsConstant) then
      Continue;
    O := LowerInt(E, 'set member');
    B.CopyTo(Acc, mtI64, B.R(B.Binary(moOr, mtI64, B.R(Acc, mtI64),
      B.R(B.Binary(moShl, mtI64, B.Imm(1, mtI64),
        B.R(B.Binary(moAnd, mtI64, O, B.Imm(63, mtI64)), mtI64)), mtI64)), mtI64));
  end;
  FOwned := False;
  Result := B.R(Acc, mtI64);
end;

function TLowerExpr.LowerIn(AExpr: TBinaryExpr): TMirOperand;
var
  Lit: TArrayLiteralExpr;
  SetType: TSetTypeDesc;
  Mask: Int64;
  I, Res, Bit: Int;
  E: TASTExpr;
  L, M: TMirOperand;
  Inside, Done, Slot: string;
begin
  if (AExpr.Right.ResolvedType = nil) or (AExpr.Right.ResolvedType.Kind <> tySet) then
    Unsupported('in over something that is not a set');
  SetType := TSetTypeDesc(AExpr.Right.ResolvedType);
  if not (AExpr.Right is TArrayLiteralExpr) then
  begin
    { a set held somewhere: the member first, then the mask; the bit the
      member names, and nothing for a member past the set's width }
    if SetType.IsJumbo() then
    begin
      { more than 64 members: the member, where the bitmap is, and the
        runtime's answer; nothing for a member past the set's width }
      L := LowerInt(AExpr.Left, 'in');
      M := B.R(B.Copy(mtPtr, LowerBigSet(AExpr.Right)), mtPtr);
      Inside := NewLabel('inset');
      Done := NewLabel('insetdone');
      Res := B.Copy(mtI8, B.Imm(0, mtI8));
      Branch(B.R(B.Compare(moICmp, mcULt, Dup(L), B.Imm(SetType.BitCount, mtI64)), mtI8),
        Inside, Done);
      StartBlock(Inside);
      B.CopyTo(Res, mtI8, B.R(B.Call('_SetIn', mtI8, [M, Dup(L)]), mtI8));
      Jump(Done);
      StartBlock(Done);
      FOwned := False;
      Exit(B.R(Res, mtI8));
    end;
    L := LowerInt(AExpr.Left, 'in');
    M := LowerInt(AExpr.Right, 'set');
    Inside := NewLabel('inset');
    Done := NewLabel('insetdone');
    Res := B.Copy(mtI8, B.Imm(0, mtI8));
    Branch(B.R(B.Compare(moICmp, mcULt, Dup(L), B.Imm(SetType.BitCount, mtI64)), mtI8),
      Inside, Done);
    StartBlock(Inside);
    Bit := B.Binary(moAnd, mtI64,
      B.R(B.Binary(moLShr, mtI64, M, Dup(L)), mtI64), B.Imm(1, mtI64));
    B.CopyTo(Res, mtI8, B.R(B.Compare(moICmp, mcNe, B.R(Bit, mtI64), B.Imm(0, mtI64)), mtI8));
    Jump(Done);
    StartBlock(Done);
    Exit(B.R(Res, mtI8));
  end;
  Lit := TArrayLiteralExpr(AExpr.Right);
  if SetType.IsJumbo() then
  begin
    { more than 64 members: a bitmap in the frame, filled member by member
      and asked through the runtime }
    L := LowerInt(AExpr.Left, 'in');
    Inc(FFormats);
    Slot := 'set' + IntToStr(FFormats);
    B.AddSlot(Slot, ((SetType.RawSize() + 7) div 8) * 8, 8);
    B.Call('memset', mtVoid, [B.R(B.SlotAddr(Slot), mtPtr), B.Imm(0, mtI64),
      B.Imm(SetType.RawSize(), mtI64)]);
    for I := 0 to Lit.Elements.Count - 1 do
    begin
      M := LowerInt(TASTExpr(Lit.Elements.Items[I]), 'set member');
      B.Call('_SetInclude', mtVoid, [B.R(B.SlotAddr(Slot), mtPtr), M]);
    end;
    Inside := NewLabel('inset');
    Done := NewLabel('insetdone');
    Res := B.Copy(mtI8, B.Imm(0, mtI8));
    Branch(B.R(B.Compare(moICmp, mcULt, Dup(L), B.Imm(SetType.BitCount, mtI64)), mtI8),
      Inside, Done);
    StartBlock(Inside);
    B.CopyTo(Res, mtI8, B.R(B.Call('_SetIn', mtI8,
      [B.R(B.SlotAddr(Slot), mtPtr), Dup(L)]), mtI8));
    Jump(Done);
    StartBlock(Done);
    Result := B.R(Res, mtI8);
    Exit;
  end;
  Mask := 0;
  for I := 0 to Lit.Elements.Count - 1 do
  begin
    E := TASTExpr(Lit.Elements.Items[I]);
    if E is TIntLiteral then
      Mask := Mask or (Int64(1) shl TIntLiteral(E).Value)
    else if (E is TIdentExpr) and TIdentExpr(E).IsConstant then
      Mask := Mask or (Int64(1) shl TIdentExpr(E).ConstValue)
    else
      Unsupported('set literal with a member computed at run time');
  end;
  L := LowerInt(AExpr.Left, 'in');
  Inside := NewLabel('inset');
  Done := NewLabel('insetdone');
  Res := B.Copy(mtI8, B.Imm(0, mtI8));
  Branch(B.R(B.Compare(moICmp, mcULt, L, B.Imm(SetType.BitCount, mtI64)), mtI8), Inside, Done);
  StartBlock(Inside);
  Bit := B.Binary(moAnd, mtI64,
    B.R(B.Binary(moLShr, mtI64, B.Imm(Mask, mtI64), Dup(L)), mtI64), B.Imm(1, mtI64));
  B.CopyTo(Res, mtI8, B.R(B.Compare(moICmp, mcNe, B.R(Bit, mtI64), B.Imm(0, mtI64)), mtI8));
  Jump(Done);
  StartBlock(Done);
  Result := B.R(Res, mtI8);
end;

function TLowerExpr.LowerExpr(AExpr: TASTExpr): TMirOperand;
var
  V: TLocal;
  Id: TIdentExpr;
  MC: TMethodCallExpr;
  Inner: TMirOperand;
  Owned: Boolean;
  Lbl, Lbl2: string;
  Fresh: Boolean;
  WBox: Int;
begin
  Result := nil;
  Owned := False;
  Fresh := False;
  if WeakNilTestOperand(AExpr) <> nil then
  begin
    { W = nil, W <> nil, Assigned(W) on a [Weak] place: the place's word is
      a box of the runtime's, or nil, and the box's first word the object,
      or nil once it is gone.  Plain loads and no reference, as upstream. }
    Inner := WeakPlace(WeakNilTestOperand(AExpr));
    WBox := B.Copy(mtPtr, B.R(B.Load(mtPtr, Inner), mtPtr));
    Lbl := NewLabel('weakbox');
    Lbl2 := NewLabel('weaknil');
    Branch(B.R(B.Compare(moICmp, mcNe, B.R(WBox, mtPtr), B.Imm(0, mtPtr)), mtI8), Lbl, Lbl2);
    StartBlock(Lbl);
    B.CopyTo(WBox, mtPtr, B.R(B.Load(mtPtr, B.R(WBox, mtPtr)), mtPtr));
    Jump(Lbl2);
    StartBlock(Lbl2);
    FOwned := False;
    FCallOwned := False;
    if (AExpr is TBinaryExpr) and (TBinaryExpr(AExpr).Op = boEQ) then
      Exit(B.R(B.Compare(moICmp, mcEq, B.R(WBox, mtPtr), B.Imm(0, mtPtr)), mtI8));
    Exit(B.R(B.Compare(moICmp, mcNe, B.R(WBox, mtPtr), B.Imm(0, mtPtr)), mtI8));
  end;
  if IsWeakSlotRead(AExpr) and (AExpr.ResolvedType.Kind = tyClass) then
  begin
    { a [Weak] variable or field read for its object: the runtime gives it
      with a reference of the statement's, given back when the statement
      ends, or nil when the object is gone or going (_WeakLoad).  To
      whoever uses it the value is borrowed.  As upstream. }
    Inner := WeakPlace(AExpr);
    Result := B.R(B.Call('_WeakLoad', mtPtr, [Inner]), mtPtr);
    HoldKindForStatement(Dup(Result), akClass);
    FOwned := False;
    FCallOwned := False;
    Exit;
  end;
  if FSection <> nil then
  begin
    { a handler's variable is module-level here }
    if (AExpr is TIdentExpr) and SectionGlobal(TIdentExpr(AExpr).Name) then
      TIdentExpr(AExpr).IsGlobal := True
    else if (AExpr is TFieldAccessExpr) and (TFieldAccessExpr(AExpr).Base = nil) and
            SectionGlobal(TFieldAccessExpr(AExpr).RecordName) then
      TFieldAccessExpr(AExpr).IsGlobal := True
    else if (AExpr is TMethodCallExpr) and (TMethodCallExpr(AExpr).ObjExpr = nil) and
            SectionGlobal(TMethodCallExpr(AExpr).ObjectName) then
      TMethodCallExpr(AExpr).IsGlobal := True;
  end;
  if AExpr is TFloatLiteral then
  begin
    if (AExpr.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> tyDouble) then
      Unsupported('float literal that is not a 64-bit float');
    Result := B.R(B.FConst(TFloatLiteral(AExpr).Value), mtF64);
  end
  else if AExpr is TIntLiteral then
  begin
    if (AExpr.ResolvedType <> nil) and (KindOf(AExpr.ResolvedType) <> vkInt) then
      Unsupported('integer literal of type ' + AExpr.ResolvedType.Name);
    Result := B.Imm(TIntLiteral(AExpr).Value, mtI64);
  end
  else if AExpr is TStringLiteral then
  begin
    if TStringLiteral(AExpr).IsCharCoerce then
      Result := B.Imm(TStringLiteral(AExpr).CharOrdValue, mtI64)
    else
    begin
      { an immortal string of upstream's pool: the value points past the
        24-byte header }
      if (AExpr.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> tyString) or (FEnv = nil) then
        Unsupported('string literal that is not a string');
      Lbl := FEnv.StringLabel(TStringLiteral(AExpr).Value);
      if Lbl = '' then
        Unsupported('string literal upstream did not pool');
      Result := B.R(B.Binary(moAdd, mtPtr, B.R(B.SymAddr(Lbl), mtPtr), B.Imm(24, mtPtr)), mtPtr);
    end;
  end
  else if AExpr is TIsExpr then
  begin
    if (TIsExpr(AExpr).ResolvedTargetType = nil) or
       (TIsExpr(AExpr).ResolvedTargetType.Kind <> tyClass) then
      Unsupported('is with a target that is not a class');
    if IsIntf(TIsExpr(AExpr).Obj.ResolvedType) then
      { an interface is tested by its object; one a call returned is kept
        until the statement ends }
      Inner := IntfObject(TIsExpr(AExpr).Obj, 'is')
    else
      Inner := LowerExpr(TIsExpr(AExpr).Obj);
    Owned := FOwned;
    if (Inner.Typ <> mtPtr) or (Owned and not Inner.IsReg) or
       (Owned <> ((TIsExpr(AExpr).Obj.ResolvedType <> nil) and
         (TIsExpr(AExpr).Obj.ResolvedType.Kind = tyClass) and
         ArcExprOwnsRef(TIsExpr(AExpr).Obj))) then
      Unsupported('is on a call''s result');
    Result := B.R(B.Call('_IsInstance', mtI8,
      [Inner, TypeInfoOf(TIsExpr(AExpr).ResolvedTargetType)]), mtI8);
    { an object a call handed over only to be tested is given up }
    if Owned then
      B.Release(akClass, B.R(Inner.Reg, mtPtr));
    Owned := False;
  end
  else if AExpr is TAsExpr then
  begin
    { the object itself, once the runtime has said it is of the class;
      else the runtime raises }
    if (AExpr.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> tyClass) or
       (TAsExpr(AExpr).Obj.ResolvedType = nil) or
       (TAsExpr(AExpr).Obj.ResolvedType.Kind <> tyClass) then
      Unsupported('as with a target that is not a class');
    Inner := LowerExpr(TAsExpr(AExpr).Obj);
    if FOwned or (Inner.Typ <> mtPtr) then
      Unsupported('as on a call''s result');
    Lbl := NewLabel('asok');
    Lbl2 := NewLabel('asbad');
    Branch(B.R(B.Call('_IsInstance', mtI8, [Dup(Inner), TypeInfoOf(AExpr.ResolvedType)]), mtI8),
      Lbl, Lbl2);
    StartBlock(Lbl2);
    B.CallList('_Raise_InvalidCast', mtVoid, FNoArgs);
    Jump(Lbl);
    StartBlock(Lbl);
    Result := Inner;
    Owned := False;
  end
  else if AExpr is TNilLiteral then
    Result := B.Imm(0, mtPtr)
  else if AExpr is TIdentExpr then
  begin
    Id := TIdentExpr(AExpr);
    if Id.LoweredExpr <> nil then
      Unsupported('property read ' + Id.Name);
    if Id.IsMetaclassRef then
    begin
      { a class named as a value: where its type information is }
      if (Id.ResolvedType is TMetaClassTypeDesc) and
         (TMetaClassTypeDesc(Id.ResolvedType).BaseClass <> nil) and
         (TMetaClassTypeDesc(Id.ResolvedType).BaseClass.Kind = tyClass) then
      begin
        { nothing is owned here, whatever the expression before left }
        FOwned := False;
        FFresh := False;
        Exit(B.R(B.SymAddr('typeinfo_' +
          ClassStem(TMetaClassTypeDesc(Id.ResolvedType).BaseClass)), mtPtr));
      end;
      Unsupported('class reference ' + Id.Name);
    end;
    if Id.IsConstant then
    begin
      if KindOf(Id.ResolvedType) = vkBool then
        Result := B.Imm(Id.ConstValue, mtI8)
      else if KindOf(Id.ResolvedType) = vkInt then
        Result := B.Imm(Id.ConstValue, mtI64)
      else if (Id.ResolvedType <> nil) and (Id.ResolvedType.Kind = tyString) and (FEnv <> nil) then
      begin
        { a string constant is the pooled literal of its value }
        Lbl := FEnv.StringLabel(Id.ConstString);
        if Lbl = '' then
          Unsupported('string constant ' + Id.Name + ' upstream did not pool');
        Result := B.R(B.Binary(moAdd, mtPtr, B.R(B.SymAddr(Lbl), mtPtr), B.Imm(24, mtPtr)), mtPtr);
      end
      else if (Id.ResolvedType <> nil) and (Id.ResolvedType.Kind = tyDouble) and
              (Id.ConstString <> '') then
        { a float constant has no storage: its text, as a literal's }
        Result := B.R(B.FConst(Id.ConstString), mtF64)
      else
        Unsupported('constant ' + Id.Name);
    end
    else if Id.IsImplicitSelf then
    begin
      if Id.ImplicitFieldInfo = nil then
        Unsupported('field ' + Id.Name + ' with no layout');
      Result := LoadAt(FieldAddr(SelfValue(), TFieldInfo(Id.ImplicitFieldInfo)),
        TFieldInfo(Id.ImplicitFieldInfo).TypeDesc, 'field');
    end
    else if Id.IsImplicitSelfMethod then
    begin
      if Id.ImplicitMethodDecl = nil then
        Unsupported('call to unresolved method ' + Id.Name);
      Result := LowerCall(TMethodDecl(Id.ImplicitMethodDecl), FNoArgs, Id.Name,
        SelfValue(), TMethodDecl(Id.ImplicitMethodDecl).VTableSlot >= 0);
      if Result = nil then
        Unsupported('procedure ' + Id.Name + ' used as a value');
      Owned := FCallOwned;
    end
    else if SameText(Id.Name, 'Self') and (FSelfReg >= 0) then
      Result := SelfValue()
    else
    begin
      V := FindVar(Id.Name);
      if Id.IsGlobal and (not Id.IsThreadVar) and (not Id.IsMetaclassRef) and
         (Id.QualifierUnit = '') and (Id.ResolvedType <> nil) then
        { a module-level variable: a place at a fixed address, read like a
          field.  What it holds is borrowed. }
        Result := LoadAt(GlobalAddr(Id.Name), Id.ResolvedType, 'global variable')
      else if Id.IsGlobal and Id.IsThreadVar and (not Id.IsMetaclassRef) and
              (Id.QualifierUnit = '') and (Id.ResolvedType <> nil) and
              (KindOf(Id.ResolvedType) <> vkNone) then
        { a thread variable: the same, at its place in the running thread }
        Result := LoadAt(ThreadAddr(Id.Name), Id.ResolvedType, 'thread variable')
      else
      begin
        if (V = nil) or Id.IsGlobal or Id.IsMetaclassRef or (Id.QualifierUnit <> '') then
          Unsupported('identifier ' + Id.Name + ' that is not a local or parameter');
        Result := ReadVar(V);
      end;
    end;
  end
  else if AExpr is TFieldAccessExpr then
  begin
    Result := LowerFieldAccess(TFieldAccessExpr(AExpr));
    if Result = nil then
      Unsupported('procedure ' + TFieldAccessExpr(AExpr).FieldName + ' used as a value');
    Owned := FCallOwned;
  end
  else if AExpr is TMethodCallExpr then
  begin
    MC := TMethodCallExpr(AExpr);
    if MC.IsMetaclassDispatch then
    begin
      { C.Create(...) where C holds a class: the instance is made from the
        class it holds when running }
      if (not MC.IsConstructorCall) or MC.IsVarParam or (MC.ResolvedClassType = nil) or
         (MC.IsGlobal and (MC.ObjExpr <> nil)) then
        Unsupported('call through a metaclass');
      if MC.ObjExpr <> nil then
        Inner := LowerExpr(MC.ObjExpr)
      else if MC.IsGlobal then
      begin
        { the class a module-level variable holds }
        if FindVar(MC.ObjectName) <> nil then
          Unsupported('call through a metaclass');
        Inner := B.R(B.Load(mtPtr, GlobalAddr(MC.ObjectName)), mtPtr);
        FOwned := False;
      end
      else
      begin
        V := FindVar(MC.ObjectName);
        if (V = nil) or (V.Desc = nil) or (V.Desc.Kind <> tyMetaClass) then
          Unsupported('call through a metaclass that is not a variable of this routine');
        Inner := ReadVar(V);
        { a class is no counted value }
        FOwned := False;
      end;
      if FOwned or (Inner.Typ <> mtPtr) then
        Unsupported('call through a metaclass');
      Result := LowerConstruct(MC.ResolvedClassType, TMethodDecl(MC.ResolvedMethod), MC.Args,
        MC.Name, Inner, MC.Line);
    end
    else
    begin
    if MC.IsGlobal and (MC.IsStaticCall or MC.IsConstructorCall) then
      Unsupported('member of a global variable');
    if (MC.LoweredCall <> nil) or MC.IsBuiltinToString or
       MC.IsBuiltinInheritsFrom then
      Unsupported('method call ' + MC.Name + ' of a kind not covered');
    if MC.IsProcFieldCall then
      Result := ProcFieldCall(MC.ObjectName, MC.ObjExpr, nil, MC.IsGlobal, MC.ProcFieldInfo,
        MC.Name, MC.Args)
    else if (MC.ResolvedClassType <> nil) and (MC.ResolvedClassType.Kind = tyInterface) then
      Result := LowerIntfCall(MC.ObjectName, MC.ObjExpr, MC.IsGlobal or MC.IsVarParam,
        MC.ResolvedClassType, MC.Name, MC.Args, MC.ResolvedType)
    else if MC.IsStaticCall then
    begin
      { TypeName.Method(): a routine with no receiver }
      if (MC.ResolvedMethod = nil) or MC.IsConstructorCall or
         (not TMethodDecl(MC.ResolvedMethod).IsStatic) then
        Unsupported('class-level member');
      Result := LowerCall(TMethodDecl(MC.ResolvedMethod), MC.Args, MC.Name);
    end
    else if MC.IsConstructorCall then
      Result := LowerConstruct(MC.ResolvedClassType, TMethodDecl(MC.ResolvedMethod), MC.Args,
        MC.Name, nil, MC.Line)
    else
      Result := LowerMemberCall(MC.ObjectName, MC.ObjExpr, nil, TMethodDecl(MC.ResolvedMethod),
        MC.Args, MC.Name, MC.ResolvedClassType, MC.IsGlobal);
    end;
    if Result = nil then
      Unsupported('procedure ' + MC.Name + ' used as a value');
    Owned := FCallOwned;
  end
  else if AExpr is TSupportsExpr then
    Result := LowerSupports(TSupportsExpr(AExpr))
  else if AExpr is TInheritedCallExpr then
  begin
    Result := LowerCall(TMethodDecl(TInheritedCallExpr(AExpr).ResolvedMethod),
      TInheritedCallExpr(AExpr).Args, TInheritedCallExpr(AExpr).Name, SelfValue());
    if Result = nil then
      Unsupported('procedure ' + TInheritedCallExpr(AExpr).Name + ' used as a value');
    Owned := FCallOwned;
  end
  else if (AExpr is TBinaryExpr) and (TBinaryExpr(AExpr).Op = boAdd) and
          (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyString) then
  begin
    Result := LowerConcat(TBinaryExpr(AExpr));
    Owned := True;
    Fresh := True;
  end
  else if (AExpr is TBinaryExpr) and (TBinaryExpr(AExpr).Op = boIn) then
    Result := LowerIn(TBinaryExpr(AExpr))
  else if AExpr is TStringSubscriptExpr then
    Result := LowerSubscript(TStringSubscriptExpr(AExpr))
  else if (AExpr is TArrayLiteralExpr) and (AExpr.ResolvedType <> nil) and
          (AExpr.ResolvedType.Kind = tySet) and (KindOf(AExpr.ResolvedType) = vkInt) then
    Result := LowerSetLiteral(TArrayLiteralExpr(AExpr))
  else if (AExpr is TArrayLiteralExpr) and (AExpr.ResolvedType <> nil) and
          (AExpr.ResolvedType.Kind = tyDynArray) and (not TArrayLiteralExpr(AExpr).IsConstArray) then
  begin
    Result := LowerDynLiteral(TArrayLiteralExpr(AExpr));
    Owned := True;
  end
  else if AExpr is TIndirectFuncCallExpr then
  begin
    { a call through an address an expression gives (a pointer cast to a
      routine type): the address first, then the arguments, as upstream }
    if (not (TIndirectFuncCallExpr(AExpr).ResolvedProcType is TProceduralTypeDesc)) or
       TProceduralTypeDesc(TIndirectFuncCallExpr(AExpr).ResolvedProcType).IsMethodPtr or
       TProceduralTypeDesc(TIndirectFuncCallExpr(AExpr).ResolvedProcType).IsReference then
      Unsupported('call through an expression that is not a plain routine address');
    Inner := LowerExpr(TIndirectFuncCallExpr(AExpr).CalleeExpr);
    if FOwned or (Inner = nil) or (Inner.Typ <> mtPtr) then
      Unsupported('call through an expression that is not a plain routine address');
    FCalleeReg := B.Copy(mtPtr, Inner);
    Result := LowerIndirectCall(TIndirectFuncCallExpr(AExpr).ResolvedProcType, 'an expression',
      False, TIndirectFuncCallExpr(AExpr).Args);
    Owned := FCallOwned;
  end
  else if AExpr is TDerefExpr then
  begin
    { P^: what a typed pointer points at, read at its type's width.  A
      string, an object or an array read this way is borrowed, as one read
      from a field is. }
    if (TDerefExpr(AExpr).Expr.ResolvedType = nil) or
       (TDerefExpr(AExpr).Expr.ResolvedType.Kind <> tyPointer) or (AExpr.ResolvedType = nil) or
       ((AExpr.ResolvedType.Kind <> tyRecord) and (KindOf(AExpr.ResolvedType) = vkNone)) then
      Unsupported('dereference of something that is not a pointer to a plain value');
    Inner := LowerExpr(TDerefExpr(AExpr).Expr);
    if FOwned or (Inner.Typ <> mtPtr) then
      Unsupported('dereference of a call''s result');
    Result := LoadAt(Inner, AExpr.ResolvedType, 'dereference');
  end
  else if AExpr is TBinaryExpr then
    Result := LowerBinary(TBinaryExpr(AExpr))
  else if AExpr is TNotExpr then
  begin
    Inner := LowerExpr(TNotExpr(AExpr).Expr);
    if Inner.Typ = mtI8 then
      Result := B.R(B.Binary(moXor, mtI8, Inner, B.Imm(1, mtI8)), mtI8)
    else if (Inner.Typ = mtI64) and (KindOf(AExpr.ResolvedType) = vkInt) then
      { not keeps its operand's type }
      Result := Narrow(B.R(B.Binary(moXor, mtI64, Inner, B.Imm(-1, mtI64)), mtI64),
        AExpr.ResolvedType)
    else
      Unsupported('not on a non-integer');
  end
  else if AExpr is TNegExpr then
  begin
    if TNegExpr(AExpr).LoweredCall <> nil then
      Exit(LowerExpr(TNegExpr(AExpr).LoweredCall));
    if (AExpr.ResolvedType <> nil) and AExpr.ResolvedType.IsFloat() then
    begin
      { the sign bit turned, as upstream turns it: -0.0 and a NaN's sign
        come out as the processor's own negation would not give them }
      if AExpr.ResolvedType.Kind = tySingle then
      begin
        Inner := LowerSingle(TNegExpr(AExpr).Expr, 'negation');
        Inner := B.R(B.Convert(moBitcast, mtI32, Inner), mtI32);
        Inner := B.R(B.Binary(moXor, mtI32, Inner, B.Imm(-2147483647 - 1, mtI32)), mtI32);
        Exit(B.R(B.Convert(moBitcast, mtF32, Inner), mtF32));
      end;
      if AExpr.ResolvedType.Kind <> tyDouble then
        Unsupported('negation of a float that is neither 32 nor 64 bits');
      Inner := LowerFloat(TNegExpr(AExpr).Expr, 'negation');
      Inner := B.R(B.Convert(moBitcast, mtI64, Inner), mtI64);
      Inner := B.R(B.Binary(moXor, mtI64, Inner, B.Imm(-9223372036854775807 - 1, mtI64)), mtI64);
      Exit(B.R(B.Convert(moBitcast, mtF64, Inner), mtF64));
    end;
    Inner := LowerInt(TNegExpr(AExpr).Expr, 'negation');
    Result := B.R(B.Binary(moSub, mtI64, B.Imm(0, mtI64), Inner), mtI64);
  end
  else if AExpr is TFuncCallExpr then
  begin
    Result := LowerFuncCall(TFuncCallExpr(AExpr));
    Owned := FCallOwned;
    Fresh := FCallFresh;
  end
  else if AExpr is TAddrOfExpr then
    Result := LowerAddrOf(TAddrOfExpr(AExpr))
  else
    Unsupported('expression ' + AExpr.ClassName);
  { A second opinion on who owns a managed value: upstream's own rule.  A
    string the runtime made is the one case it calls unowned, and there the
    reference is the one FreshString took. }
  { (What an inherited call returns upstream takes for borrowed, so it takes
    a reference more and never gives it back: here it is owned, as what
    any other call returns.) }
  if IsManaged(AExpr.ResolvedType) and (Result.Typ = mtPtr) and
     (not ((AExpr is TInheritedCallExpr) and Owned)) and
     ((Owned and not Fresh) <> ArcExprOwnsRef(AExpr)) then
  begin
    Lbl := AExpr.ClassName;
    if AExpr is TFuncCallExpr then
      Lbl := 'the call to ' + TFuncCallExpr(AExpr).Name;
    Unsupported('ownership of ' + Lbl + ' that upstream sees differently');
  end;
  FOwned := Owned;
  FFresh := Fresh;
end;

function TLowerExpr.LowerInt(AExpr: TASTExpr; const AWhat: string): TMirOperand;
begin
  Result := LowerExpr(AExpr);
  if (Result.Typ <> mtI64) or (KindOf(AExpr.ResolvedType) <> vkInt) then
    Unsupported(AWhat + ' of a non-integer');
end;

{ AExpr where a 64-bit float is wanted.  An integer is converted, as
  upstream converts it: a literal is the number the assembler reads in
  'N.0', any other the conversion of its signed 64 bits.  FOwned is left
  False: a float is never owned. }
function TLowerExpr.LowerFloat(AExpr: TASTExpr; const AWhat: string): TMirOperand;
var
  T: TTypeDesc;
begin
  T := AExpr.ResolvedType;
  if AExpr is TIntLiteral then
  begin
    FOwned := False;
    Exit(B.R(B.FConst(IntToStr(TIntLiteral(AExpr).Value) + '.0'), mtF64));
  end;
  if (T <> nil) and (T.Kind in [tyInteger, tyInt64, tyInt8, tySmallInt, tyByte, tyWord,
     tyUInt32, tyUInt64]) then
  begin
    { the 64 bits the integer is read into, taken as signed: upstream's
      conversion, for the unsigned kinds too }
    Result := B.R(B.Convert(moSIToFP, mtF64, LowerInt(AExpr, AWhat)), mtF64);
    FOwned := False;
    Exit;
  end;
  if (T <> nil) and (T.Kind = tySingle) then
  begin
    { a 32-bit float widened }
    Result := LowerExpr(AExpr);
    if FOwned or (Result.Typ <> mtF32) then
      Unsupported(AWhat + ' that is not a float');
    Exit(B.R(B.Convert(moFPExt, mtF64, Result), mtF64));
  end;
  if (T = nil) or (T.Kind <> tyDouble) then
    Unsupported(AWhat + ' that is not a 64-bit float');
  Result := LowerExpr(AExpr);
  if FOwned or (Result.Typ <> mtF64) then
    Unsupported(AWhat + ' that is not a 64-bit float');
end;

{ AExpr as the value of a place of type ADest. }
function TLowerExpr.LowerValueOf(AExpr: TASTExpr; ADest: TTypeDesc): TMirOperand;
begin
  if IsBigSet(ADest) then
    Result := LowerBigSet(AExpr, ADest)
  else if KindOf(ADest) = vkFloat then
    Result := LowerFloat(AExpr, 'value of a float')
  else if KindOf(ADest) = vkF32 then
  begin
    { only a value that is already 32 bits wide: narrowing one is the
      cast's work }
    if (AExpr.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> tySingle) then
    begin
      { a wider float, or an integer: worked out at 64 bits and narrowed
        where it is stored, as upstream has it }
      Result := B.R(B.Convert(moFPTrunc, mtF32, LowerFloat(AExpr, 'value of a float')), mtF32);
      FOwned := False;
      Exit;
    end;
    Result := LowerExpr(AExpr);
    if FOwned or (Result.Typ <> mtF32) then
      Unsupported('value of a 32-bit float from another type');
  end
  else
    Result := LowerExpr(AExpr);
end;

{ + - * / and mod between floats: each side as a float, left first.  The
  remainder is the runtime's. }
function TLowerExpr.LowerFloatBinary(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
begin
  L := LowerFloat(AExpr.Left, 'float operand');
  R := LowerFloat(AExpr.Right, 'float operand');
  case AExpr.Op of
    boAdd:   Result := B.R(B.Binary(moFAdd, mtF64, L, R), mtF64);
    boSub:   Result := B.R(B.Binary(moFSub, mtF64, L, R), mtF64);
    boMul:   Result := B.R(B.Binary(moFMul, mtF64, L, R), mtF64);
    boSlash: Result := B.R(B.Binary(moFDiv, mtF64, L, R), mtF64);
  else
    Result := B.R(B.Call('_BlaiseFMod', mtF64, [L, R]), mtF64);
  end;
  FOwned := False;
end;

{ AExpr as a 32-bit float: one that is so already, or a 64-bit float or an
  integer narrowed, as upstream narrows an operand to the width of the
  operation (EmitXmm0WidthAdjust). }
function TLowerExpr.LowerSingle(AExpr: TASTExpr; const AWhat: string): TMirOperand;
begin
  if (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tySingle) and
     not (AExpr is TIntLiteral) then
  begin
    Result := LowerExpr(AExpr);
    if FOwned or (Result.Typ <> mtF32) then
      Unsupported(AWhat + ' that is not a 32-bit float');
    Exit;
  end;
  Result := B.R(B.Convert(moFPTrunc, mtF32, LowerFloat(AExpr, AWhat)), mtF32);
  FOwned := False;
end;

{ + - * / and mod whose result is a 32-bit float: worked out at 32 bits,
  as upstream has it, each side narrowed first when it is wider.  mod is
  the runtime's, which works at 64. }
function TLowerExpr.LowerSingleBinary(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
begin
  L := LowerSingle(AExpr.Left, 'float operand');
  R := LowerSingle(AExpr.Right, 'float operand');
  case AExpr.Op of
    boAdd:   Result := B.R(B.Binary(moFAdd, mtF32, L, R), mtF32);
    boSub:   Result := B.R(B.Binary(moFSub, mtF32, L, R), mtF32);
    boMul:   Result := B.R(B.Binary(moFMul, mtF32, L, R), mtF32);
    boSlash: Result := B.R(B.Binary(moFDiv, mtF32, L, R), mtF32);
  else
    begin
      L := B.R(B.Convert(moFPExt, mtF64, L), mtF64);
      R := B.R(B.Convert(moFPExt, mtF64, R), mtF64);
      Result := B.R(B.Convert(moFPTrunc, mtF32,
        B.R(B.Call('_BlaiseFMod', mtF64, [L, R]), mtF64)), mtF32);
    end;
  end;
  FOwned := False;
end;

function TLowerExpr.LowerCondition(AExpr: TASTExpr): TMirOperand;
begin
  Result := LowerExpr(AExpr);
  if Result.Typ <> mtI8 then
    Unsupported('condition that is not Boolean');
end;

{ A field written as a place to store into: F inside a method, or Obj.F. }
function TLowerExpr.IsFieldPlace(AExpr: TASTExpr): Boolean;
begin
  Result := ((AExpr is TIdentExpr) and TIdentExpr(AExpr).IsImplicitSelf) or
    (AExpr is TFieldAccessExpr);
end;

{ Where an array is kept: for a static array the address of its elements,
  for a dynamic one the address of the variable that points to them (nil
  when it is empty).  Only an array that is a field, so far. }
{ A set of more than 64 members: where its bitmap is.  One written out is
  built in a block of the frame, member by member; a union goes to a block
  of its own; one a call returns comes in the block the call was given. }
function TLowerExpr.LowerBigSet(AExpr: TASTExpr; AType: TTypeDesc = nil): TMirOperand;
var
  Slot: string;
  A, I: Int;
  M, L, R: TMirOperand;
  V: TLocal;
  Field: TFieldInfo;
  Lit: TArrayLiteralExpr;
begin
  Result := nil;
  if AType = nil then
    AType := AExpr.ResolvedType;
  if not IsBigSet(AType) then
    Unsupported('set expression of a kind not covered');
  if AExpr is TArrayLiteralExpr then
  begin
    Lit := TArrayLiteralExpr(AExpr);
    Inc(FFormats);
    Slot := 'set' + IntToStr(FFormats);
    B.AddSlot(Slot, ((AType.RawSize() + 7) div 8) * 8, 8);
    A := B.SlotAddr(Slot);
    B.Call('memset', mtVoid, [B.R(A, mtPtr), B.Imm(0, mtI64), B.Imm(AType.RawSize(), mtI64)]);
    for I := 0 to Lit.Elements.Count - 1 do
    begin
      M := LowerInt(TASTExpr(Lit.Elements.Items[I]), 'set member');
      B.Call('_SetInclude', mtVoid, [B.R(A, mtPtr), M]);
    end;
    FOwned := False;
    Exit(B.R(A, mtPtr));
  end;
  if (AExpr is TBinaryExpr) and (TBinaryExpr(AExpr).Op = boAdd) then
  begin
    L := B.R(B.Copy(mtPtr, LowerBigSet(TBinaryExpr(AExpr).Left, AType)), mtPtr);
    R := B.R(B.Copy(mtPtr, LowerBigSet(TBinaryExpr(AExpr).Right, AType)), mtPtr);
    Inc(FFormats);
    Slot := 'set' + IntToStr(FFormats);
    B.AddSlot(Slot, ((AType.RawSize() + 7) div 8) * 8, 8);
    A := B.SlotAddr(Slot);
    B.Call('_SetUnion', mtVoid, [B.R(A, mtPtr), L, R, B.Imm(AType.RawSize(), mtI64)]);
    FOwned := False;
    Exit(B.R(A, mtPtr));
  end;
  if (not IsBigSet(AExpr.ResolvedType)) or (AExpr.ResolvedType.RawSize() <> AType.RawSize()) then
    Unsupported('set expression of a kind not covered');
  if IsFieldPlace(AExpr) then
  begin
    Result := FieldPlace(AExpr, 'set', Field);
    FOwned := False;
    Exit;
  end;
  if (AExpr is TIdentExpr) and (TIdentExpr(AExpr).ConstArraySymbol <> '') then
  begin
    { a constant set: its bitmap, at the label the semantic pass gave it }
    if (FEnv = nil) or not FEnv.HasSymbol(TIdentExpr(AExpr).ConstArraySymbol) then
      Unsupported('constant set ' + TIdentExpr(AExpr).Name + ' whose label is not in the program');
    FOwned := False;
    Exit(B.R(B.SymAddr(TIdentExpr(AExpr).ConstArraySymbol), mtPtr));
  end;
  if IsGlobalPlace(AExpr) then
  begin
    FOwned := False;
    Exit(GlobalAddr(TIdentExpr(AExpr).Name));
  end;
  if AExpr is TIdentExpr then
  begin
    V := FindVar(TIdentExpr(AExpr).Name);
    if (V = nil) or TIdentExpr(AExpr).IsGlobal or TIdentExpr(AExpr).IsImplicitSelfMethod or
       TIdentExpr(AExpr).IsConstant or (TIdentExpr(AExpr).QualifierUnit <> '') or
       (not V.ByRef) or (V.Slot <> '') or not IsBigSet(V.Desc) then
      Unsupported('set expression of a kind not covered');
    FOwned := False;
    Exit(B.R(V.Reg, mtPtr));
  end;
  if ((AExpr is TFuncCallExpr) and (TFuncCallExpr(AExpr).ResolvedDecl <> nil) and
      (not TFuncCallExpr(AExpr).IsTypeCast)) or
     ((AExpr is TMethodCallExpr) and (TMethodCallExpr(AExpr).ResolvedMethod <> nil)) then
  begin
    Result := LowerExpr(AExpr);
    if (not Result.IsReg) or (Result.Typ <> mtPtr) then
      Unsupported('set expression of a kind not covered');
    FOwned := False;
    Exit;
  end;
  Unsupported('set expression of a kind not covered');
end;

function TLowerExpr.ArrayStorage(AExpr: TASTExpr; out AArr: TTypeDesc): TMirOperand;
var
  Field: TFieldInfo;
  V: TLocal;
begin
  if IsBigSet(AExpr.ResolvedType) then
  begin
    AArr := AExpr.ResolvedType;
    Exit(LowerBigSet(AExpr));
  end;
  if (AExpr is TFieldAccessExpr) and TFieldAccessExpr(AExpr).IsClassVarRead and
     (TFieldAccessExpr(AExpr).ClassVarEmitName <> '') and (AExpr.ResolvedType <> nil) and
     (AExpr.ResolvedType.Kind in [tyDynArray, tyStaticArray]) and
     (ElemTypeOf(AExpr.ResolvedType) <> nil) and (FEnv <> nil) and
     FEnv.HasSymbol(TFieldAccessExpr(AExpr).ClassVarEmitName) then
  begin
    { a static variable that is an array: a global under its label }
    AArr := AExpr.ResolvedType;
    Exit(B.R(B.SymAddr(TFieldAccessExpr(AExpr).ClassVarEmitName), mtPtr));
  end;
  if not IsFieldPlace(AExpr) then
  begin
    { a local or a parameter: the variable's own place in the frame, or the
      caller's when it came by reference }
    V := nil;
    if (AExpr is TIdentExpr) and (TIdentExpr(AExpr).ConstArraySymbol <> '') and
       (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyStaticArray) and
       (ElemTypeOf(AExpr.ResolvedType) <> nil) then
    begin
      { a table of constants, at the label the semantic pass gave it }
      if (FEnv = nil) or not FEnv.HasSymbol(TIdentExpr(AExpr).ConstArraySymbol) then
        Unsupported('table of constants ' + TIdentExpr(AExpr).Name + ' whose label is not in the program');
      AArr := AExpr.ResolvedType;
      Exit(B.R(B.SymAddr(TIdentExpr(AExpr).ConstArraySymbol), mtPtr));
    end;
    if (AExpr is TIdentExpr) and (AExpr.ResolvedType <> nil) and
       (AExpr.ResolvedType.Kind = tyOpenArray) then
    begin
      { an open array this routine received: the caller's elements }
      V := OpenArrayVar(AExpr);
      AArr := V.Desc;
      Exit(B.R(V.Reg, mtPtr));
    end;
    if (AExpr is TIdentExpr) and TIdentExpr(AExpr).IsGlobal and (FindVar(TIdentExpr(AExpr).Name) = nil) and
       (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind in [tyDynArray, tyStaticArray]) and
       (ElemTypeOf(AExpr.ResolvedType) <> nil) then
    begin
      { a module-level array, a table of constants among them }
      AArr := AExpr.ResolvedType;
      Exit(GlobalAddr(TIdentExpr(AExpr).Name));
    end;
    if (AExpr is TStringSubscriptExpr) and (AExpr.ResolvedType <> nil) and
       (AExpr.ResolvedType.Kind in [tyDynArray, tyStaticArray]) and
       (ElemTypeOf(AExpr.ResolvedType) <> nil) and
       (TStringSubscriptExpr(AExpr).StrExpr.ResolvedType <> nil) and
       (TStringSubscriptExpr(AExpr).StrExpr.ResolvedType.Kind in [tyDynArray, tyStaticArray]) and
       QuietIndex(TStringSubscriptExpr(AExpr).IndexExpr) then
    begin
      { an array that is an element of another: where that element is }
      Result := ArrayStorage(TStringSubscriptExpr(AExpr).StrExpr, AArr);
      Result := ElemAddr(Result, AArr,
        LowerInt(TStringSubscriptExpr(AExpr).IndexExpr, 'array index'));
      AArr := AExpr.ResolvedType;
      Exit;
    end;
    if ((AExpr is TFuncCallExpr) or (AExpr is TMethodCallExpr)) and (AExpr.ResolvedType <> nil) and
       (AExpr.ResolvedType.Kind = tyDynArray) and (ElemTypeOf(AExpr.ResolvedType) <> nil) and
       ArcExprOwnsRef(AExpr) then
    begin
      { the array a call returns: asked for once, kept in a word of the
        frame until the statement ends, and read from there }
      Result := LowerExpr(AExpr);
      if (not FOwned) or (Result = nil) or (Result.Typ <> mtPtr) then
        Unsupported('array a call returns that is not owned');
      HoldForStatement(Result, AExpr.ResolvedType);
      FOwned := False;
      AArr := AExpr.ResolvedType;
      Exit(B.R(B.SlotAddr(FStmtHeld.Strings[FStmtHeld.Count - 1]), mtPtr));
    end;
    if (AExpr is TIdentExpr) and (not TIdentExpr(AExpr).IsGlobal) then
      V := FindVar(TIdentExpr(AExpr).Name);
    if (V <> nil) and (IsPlainStaticArray(V.Desc) or (CountedArrayFields(V.Desc) <> '')) and
       V.ByRef and (V.Slot = '') and (not V.IsConst) and
       ((V.Fields <> '') or IsPlainStaticArray(V.Desc)) then
    begin
      { a fixed array of this routine's: its block of the frame }
      AArr := V.Desc;
      Exit(B.R(V.Reg, mtPtr));
    end;
    if (V = nil) or (V.Desc = nil) or (V.Desc.Kind <> tyDynArray) or
       ((V.Slot = '') and not V.ByRef) then
      Unsupported('array that is not a field or a local dynamic array');
    AArr := V.Desc;
    if ElemTypeOf(AArr) = nil then
      Unsupported('subscript of something that is not an array');
    Exit(AddrOf(V));
  end;
  Result := FieldPlace(AExpr, 'array', Field);
  AArr := Field.TypeDesc;
  if (AArr = nil) or not (AArr.Kind in [tyDynArray, tyStaticArray]) or (ElemTypeOf(AArr) = nil) then
    Unsupported('subscript of something that is not an array');
end;

{ The address of element AIdx, after the range check upstream makes: a
  dynamic array must not be nil and the index must be below the length kept
  before its elements; a static array's index must be within its bounds. }
function TLowerExpr.ElemAddr(AStorage: TMirOperand; AArr: TTypeDesc;
  AIdx: TMirOperand): TMirOperand;
var
  P, Rel: TMirOperand;
  Len, Size: Int;
  SA: TStaticArrayTypeDesc;
  Fail, Check, Ok: string;
begin
  if AArr.Kind = tyDynArray then
  begin
    Fail := NewLabel('rngfail');
    Ok := NewLabel('rngok');
    Size := ElemTypeOf(AArr).RawSize();
    Check := NewLabel('rngcheck');
    P := B.R(B.Load(mtPtr, AStorage), mtPtr);
    Branch(B.R(B.Compare(moICmp, mcNe, P, B.Imm(0, mtPtr)), mtI8), Check, Fail);
    StartBlock(Check);
    Len := B.Load(mtI64, B.R(B.Binary(moSub, mtPtr, Dup(P), B.Imm(8, mtPtr)), mtPtr));
    Branch(B.R(B.Compare(moICmp, mcULt, Dup(AIdx), B.R(Len, mtI64)), mtI8), Ok, Fail);
    Rel := AIdx;
  end
  else if AArr.Kind = tyOpenArray then
  begin
    { the check is around the index, made against the last one }
    Size := ElemTypeOf(AArr).RawSize();
    P := AStorage;
    Rel := AIdx;
  end
  else
  begin
    { the semantic pass has already put the check around the index (an
      index check, lowered as a built-in), or proved a constant in range }
    SA := TStaticArrayTypeDesc(AArr);
    Size := ElemTypeOf(AArr).ByteSize();
    P := AStorage;
    if SA.LowBound = 0 then
      Rel := AIdx
    else
      Rel := B.R(B.Binary(moSub, mtI64, Dup(AIdx), B.Imm(SA.LowBound, mtI64)), mtI64);
  end;
  if AArr.Kind = tyDynArray then
  begin
    StartBlock(Fail);
    B.CallList('_Raise_RangeError', mtVoid, FNoArgs);
    Jump(Ok);
    StartBlock(Ok);
  end;
  Result := B.R(B.Binary(moAdd, mtPtr, Dup(P), B.R(B.Convert(moBitcast, mtPtr,
    B.R(B.Binary(moMul, mtI64, Dup(Rel), B.Imm(Size, mtI64)), mtI64)), mtPtr)), mtPtr);
end;

{ a thread variable of this module, named plainly }
function TLowerExpr.IsThreadPlace(AExpr: TASTExpr): Boolean;
begin
  Result := (AExpr is TIdentExpr) and TIdentExpr(AExpr).IsGlobal and
    TIdentExpr(AExpr).IsThreadVar and (not TIdentExpr(AExpr).IsConstant) and
    (not TIdentExpr(AExpr).IsMetaclassRef) and (TIdentExpr(AExpr).QualifierUnit = '') and
    (AExpr.ResolvedType <> nil);
end;

function TLowerExpr.IsGlobalPlace(AExpr: TASTExpr): Boolean;
begin
  Result := (AExpr is TIdentExpr) and TIdentExpr(AExpr).IsGlobal and
    (not TIdentExpr(AExpr).IsThreadVar) and (not TIdentExpr(AExpr).IsConstant) and
    (not TIdentExpr(AExpr).IsMetaclassRef) and (TIdentExpr(AExpr).QualifierUnit = '') and
    (AExpr.ResolvedType <> nil);
end;

{ The address of that field.  The object is one the routine borrows: a
  variable, Self, or a field reached from them. }
function TLowerExpr.FieldPlace(AExpr: TASTExpr; const AWhat: string;
  out AField: TFieldInfo; AIndexed: Boolean = False): TMirOperand;
var
  FA: TFieldAccessExpr;
  Recv: TMirOperand;
  RecvType: TTypeDesc;
  Base: TFieldInfo;
  WeakOk: Boolean;
begin
  { asked for this field only, not for those met on the way to it }
  WeakOk := FWeakPlaceOk;
  FWeakPlaceOk := False;
  if AExpr is TIdentExpr then
  begin
    AField := TFieldInfo(TIdentExpr(AExpr).ImplicitFieldInfo);
    if (AField = nil) or (AField.IsWeak and not WeakOk) or AField.IsUnretained then
      Unsupported(AWhat + ' of a field that is weak or unretained');
    Exit(FieldAddr(SelfValue(), AField));
  end;
  FA := TFieldAccessExpr(AExpr);
  if FA.IsConstant or FA.IsMethodCall or (FA.PropRead <> nil) or
     ((FA.PropIndexExpr <> nil) and not AIndexed) or
     (FA.FieldInfo = nil) or (FA.LoweredSubscript <> nil) or
     (FA.IsGlobal and (FA.IsImplicitSelf or (FA.Base <> nil))) then
    Unsupported(AWhat + ' of a member that is not a field of a class instance');
  AField := FA.FieldInfo;
  if (AField.IsWeak and not WeakOk) or AField.IsUnretained then
    Unsupported(AWhat + ' of a field that is weak or unretained');
  Base := nil;
  if FA.IsImplicitSelf then
    Base := FA.ImplicitBaseInfo;
  Recv := LowerReceiver(FA.RecordName, FA.Base, Base, RecvType,
    GlobalKind(FA.IsGlobal, FA.IsClassAccess));
  if (not FRecvRecord) and not PlaceHolds(RecvType, FA.IsClassAccess) then
    Unsupported('field of a value of type ' + RecvType.Name);
  if FOwned then
  begin
    { an array that is a field of the object a call gave: the object is
      kept to the statement's end, as upstream keeps it, and the array is
      read where it is }
    { the same for a closure field compared with nil }
    if (AField.TypeDesc = nil) or
       not ((AField.TypeDesc.Kind in [tyDynArray, tyStaticArray]) or
            { a [Weak] field, read through the runtime or tested for nil
              where it is }
            (WeakOk and AField.IsWeak) or
            ((IsRefProc(AField.TypeDesc) or IsMethodPtr(AField.TypeDesc)) and
             (AWhat = 'closure compared')) or
            { or a closure field copied into a closure's place }
            (IsRefProc(AField.TypeDesc) and
             ((AWhat = 'closure assigned from something that is not a variable or a field') or
              (AWhat = 'Assigned of a closure that is not a variable or a field')))) or
       (RecvType = nil) or (RecvType.Kind <> tyClass) or (Recv.Typ <> mtPtr) or
       ((FA.PropIndexExpr <> nil) and not QuietIndex(FA.PropIndexExpr)) then
      Unsupported(AWhat + ' of a field of a call''s result');
    HoldForStatement(Recv, RecvType);
    FOwned := False;
    { what is read from the array is borrowed, whoever owned the object }
    FCallOwned := False;
  end;
  Result := FieldAddr(Recv, AField);
end;

end.
