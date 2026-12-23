{ blaise-mir — lowering: calls. }
unit mir.lower.calls;

{ Calls: receivers, arguments, methods, constructors and the routines the
  compiler provides. }

interface

uses
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen, blaise.codegen.arcshapes,
  mir.types, mir.instr, mir.build, mir.lower.base;

type
  TLowerCalls = class(TLowerBase)
  protected
    function LowerReceiver(const AName: string; AExpr: TASTExpr; AImplicitBase: TFieldInfo;
      out AType: TTypeDesc; AGlobal: Int = 0): TMirOperand;
    function CaptureAddress(const AName, ACallee: string): TMirOperand;
    function LowerMemberCall(const AName: string; AExpr: TASTExpr; AImplicitBase: TFieldInfo;
      ADecl: TMethodDecl; AArgs: TObjectList; const AMember: string;
      AGlobalClass: TTypeDesc = nil; AIsGlobal: Boolean = False): TMirOperand;
    procedure DiscardResult(AValue: TMirOperand; ADecl: TMethodDecl);
    function LowerGetterByName(const AName: string; AExpr: TASTExpr; AImplicitBase: TFieldInfo;
      AOwner: TTypeDesc; const AMethod: string; AVSlot: Int; ARet: TTypeDesc): TMirOperand;
    function LowerIndirectCall(AProc: TObject; const AName: string; AGlobal: Boolean;
      AArgs: TObjectList; AField: TFieldInfo = nil; APlace: Int = -1): TMirOperand;
    function MethodPtrArgument(AExpr: TASTExpr; const AName: string;
      ADest: TMirOperand = nil): TMirOperand;
    procedure AssignMethodPtr(ADest: TMirOperand; AExpr: TASTExpr);
    function LowerSupports(AExpr: TSupportsExpr): TMirOperand;
    function ClosureArgument(AExpr: TASTExpr; const AName: string): TMirOperand;
    procedure IntfArgument(AExpr: TASTExpr; AParamType: TTypeDesc; const AName: string;
      AOps: TObjectList);
    function ClosurePlace(AExpr: TASTExpr; const AWhat: string): TMirOperand;
    procedure FillClosure(ADest: Int; AME: TAnonMethodExpr; const AName: string);
    procedure AssignClosure(ADest: Int; AExpr: TASTExpr; AMode: Int);
    procedure HoldEnv(AEnv: Int);
    function ProcFieldCall(const AObj: string; AExpr: TASTExpr; ABase: TFieldInfo;
      AGlobal: Boolean; AField: TFieldInfo; const AName: string; AArgs: TObjectList): TMirOperand;
    function ArgHoisted(AArg: TASTExpr; AByRef, AOpen, AStrParam, APinPlain: Boolean): Boolean;
    procedure OpenArrayArgumentOf(AExpr: TASTExpr; AOpenType: TTypeDesc; const AName: string;
      out AData, AHigh: TMirOperand);
    procedure OpenArrayArgument(AExpr: TASTExpr; AParam: TMethodParam; const AName: string;
      out AData, AHigh: TMirOperand);
    function MethodPtrPlace(AExpr: TASTExpr): TMirOperand;
    function IntfVar(AExpr: TASTExpr; const AName, AWhat: string): TLocal;
    function IntfObject(AExpr: TASTExpr; const AWhat: string): TMirOperand;
    function WeakPlace(AExpr: TASTExpr): TMirOperand;
    function WeakQuiet(AExpr: TASTExpr): Boolean;
    function WeakIntfPair(ASlot: TMirOperand): Int;
    procedure IntfWords(AExpr: TASTExpr; const AName: string; AIsGlobal: Boolean;
      ABase: TFieldInfo; const AWhat: string; out AObj, ATab: Int; out AHeld: Boolean);
    function LowerIntfCall(const AObjName: string; AObjExpr: TASTExpr; AIsGlobal: Boolean;
      AIntf: TTypeDesc; const AMethod: string; AArgs: TObjectList;
      ARet: TTypeDesc; ABase: TFieldInfo = nil): TMirOperand;
    function AddressArgument(AExpr: TASTExpr; AParam: TMethodParam; const AName: string): TMirOperand;
    function FixedArrayArgument(AExpr: TASTExpr; AParam: TMethodParam; const AName: string): TMirOperand;
    function LowerCall(ADecl: TMethodDecl; AArgs: TObjectList; const AName: string;
      ASelf: TMirOperand = nil; AVirtual: Boolean = False;
      const AGlobalSelf: string = ''): TMirOperand;
    function ClassStem(AType: TTypeDesc): string;
    function TypeInfoOf(AType: TTypeDesc): TMirOperand;
    function CtorAllocate(AType: TTypeDesc; AMeta: TMirOperand; ALine: Int): Int;
    function LowerConstruct(AType: TTypeDesc; ADecl: TMethodDecl; AArgs: TObjectList;
      const AName: string; AMeta: TMirOperand = nil; ALine: Int = 0): TMirOperand;
    function LowerFuncCall(ACall: TFuncCallExpr): TMirOperand;
    function LowerFormat(ACall: TFuncCallExpr): TMirOperand;
    function LowerBuiltin(ACall: TFuncCallExpr; out AFresh: Boolean): TMirOperand;
    function LowerBuiltinProc(ACall: TProcCall): Boolean;
  end;

implementation


function TLowerCalls.LowerReceiver(const AName: string; AExpr: TASTExpr;
  AImplicitBase: TFieldInfo; out AType: TTypeDesc; AGlobal: Int = 0): TMirOperand;
var
  V: TLocal;
begin
  AType := nil;
  FRecvRecord := False;
  if (AExpr = nil) and (AGlobal <> 0) then
  begin
    { a module-level variable: the object it holds, or the record it is.
      Its type is not looked up: the access says which of the two it is. }
    FOwned := False;
    Result := GlobalAddr(AName);
    if AGlobal = 1 then
      Result := B.R(B.Load(mtPtr, Result), mtPtr)
    else
      FRecvRecord := True;
    Exit;
  end;
  if AExpr <> nil then
  begin
    Result := LowerExpr(AExpr);
    AType := AExpr.ResolvedType;
    if AType = nil then
      Unsupported('receiver with no resolved type');
    Exit;
  end;
  FOwned := False;
  if AImplicitBase <> nil then
  begin
    AType := AImplicitBase.TypeDesc;
    Result := LoadAt(FieldAddr(SelfValue(), AImplicitBase), AType, 'field');
  end
  else if SameText(AName, 'Self') and (FSelfReg >= 0) then
  begin
    Result := SelfValue();
    { in a record's method Self is the record's address }
    if FDecl.IsRecordMethod then
      FRecvRecord := True;
  end
  else
  begin
    V := FindVar(AName);
    if V = nil then
      Unsupported('receiver ' + AName + ' that is not a local or parameter');
    AType := V.Desc;
    Result := ReadVar(V);
  end;
end;

{ Recv.Method(Args), the receiver given as for LowerReceiver.  Returns nil
  for a procedure. }
function TLowerCalls.LowerMemberCall(const AName: string; AExpr: TASTExpr;
  AImplicitBase: TFieldInfo; ADecl: TMethodDecl; AArgs: TObjectList;
  const AMember: string; AGlobalClass: TTypeDesc = nil; AIsGlobal: Boolean = False): TMirOperand;
var
  Recv: TMirOperand;
  RecvType: TTypeDesc;
  Dest, IDest, Mark: Int;
  Virt, Getter: Boolean;
begin
  if ADecl = nil then
    Unsupported('call to unresolved method ' + AMember);
  Virt := (ADecl.VTableSlot >= 0) and not FGetterStatic;
  FGetterStatic := False;
  Getter := FGetterCall;
  FGetterCall := False;
  if AIsGlobal then
  begin
    { the object a module-level variable holds: borrowed, like a field's }
    if (AExpr = nil) and (AImplicitBase = nil) and (AGlobalClass <> nil) and
       (AGlobalClass.Kind = tyRecord) and ADecl.IsRecordMethod and (not ADecl.IsStatic) then
      { a module-level record: the method gets its address }
      Exit(LowerCall(ADecl, AArgs, AMember, GlobalAddr(AName), False));
    if (AExpr <> nil) or (AImplicitBase <> nil) or (AGlobalClass = nil) or
       (AGlobalClass.Kind <> tyClass) then
      Unsupported('member of a global variable');
    { read after the arguments and kept alive for the call, as upstream
      has it: the call may give the variable another object }
    Exit(LowerCall(ADecl, AArgs, AMember, nil, Virt, AName));
  end
  else
  begin
    { the place a record result is to come back in is this call's, not one
      of a call that yields the receiver }
    Dest := FRecDestReg;
    IDest := FIntfDestReg;
    FRecDestReg := -1;
    FIntfDestReg := -1;
    if (Dest >= 0) and (AExpr <> nil) and ExprMayCall(AExpr) and
       (ADecl.ResolvedReturnType <> nil) and (ADecl.ResolvedReturnType.Kind = tyRecord) then
    begin
      { upstream gives up what the place held, and clears it, before it
        evaluates anything of the call: the receiver's own call finds it so }
      if not IsPlainRecord(ADecl.ResolvedReturnType) then
        ReleaseFields(RecordFields(ADecl.ResolvedReturnType), Dest);
      if RecordResultBySret(ADecl.ResolvedReturnType) then
        B.Call('memset', mtVoid, [B.R(Dest, mtPtr), B.Imm(0, mtI64),
          B.Imm(ADecl.ResolvedReturnType.RawSize(), mtI64)]);
    end;
    Recv := LowerReceiver(AName, AExpr, AImplicitBase, RecvType);
    FRecDestReg := Dest;
    FIntfDestReg := IDest;
  end;
  if (RecvType <> nil) and (RecvType.Kind = tyRecord) and ADecl.IsRecordMethod and
     (not ADecl.IsStatic) and (not FOwned) and (Recv.Typ = mtPtr) then
    { a record's value is where it is: the method gets that address }
    Exit(LowerCall(ADecl, AArgs, AMember, Recv, False));
  if (RecvType <> nil) and (RecvType.Kind <> tyClass) then
    Unsupported('method call on a value of type ' + RecvType.Name);
  if FOwned and Getter and (RecvType <> nil) and (RecvType.Kind = tyClass) and (Recv.Typ = mtPtr) then
  begin
    { a property read on an object a call handed over: upstream gives the
      object back as soon as the getter has returned, where a method's
      receiver lasts the statement }
    Mark := FHeld.Count;
    HoldKind(Dup(Recv), akClass);
    Result := LowerCall(ADecl, AArgs, AMember, Recv, Virt);
    Dest := Ord(FCallOwned);
    DropTemps(Mark);
    FCallOwned := Dest <> 0;
    Exit;
  end;
  if FOwned then
    HoldForStatement(Recv, RecvType)
  else if (not FNoRecvHold) and (RecvType <> nil) and (RecvType.Kind = tyClass) and
          (not ADecl.IsRecordMethod) and (not ADecl.IsStatic) and (not ADecl.IsConstructor) and
          (not SameText(ADecl.Name, 'Destroy')) and (Recv.Typ = mtPtr) and
          not RecvHeld(AName, AExpr, AImplicitBase) then
  begin
    { a method can drop the last reference to the object it runs on: one
      the routine does not keep alive itself gets a reference until the
      statement ends, as upstream has it }
    B.Retain(akClass, Dup(Recv));
    HoldForStatement(Recv, RecvType);
  end;
  Result := LowerCall(ADecl, AArgs, AMember, Recv, Virt);
end;

{ Obj.Prop read through a getter whose declaration the semantic pass did
  not find (the property's class is declared in a unit this one reaches
  only through another): upstream calls it by the owner's symbol, or
  through the vtable, with the receiver treated as any method's. }
function TLowerCalls.LowerGetterByName(const AName: string; AExpr: TASTExpr;
  AImplicitBase: TFieldInfo; AOwner: TTypeDesc; const AMethod: string; AVSlot: Int;
  ARet: TTypeDesc): TMirOperand;
var
  Recv: TMirOperand;
  RecvType: TTypeDesc;
  Ret: TMirType;
  VT, Fn, Reg, Mark: Int;
begin
  if (ARet = nil) or (KindOf(ARet) = vkNone) or IsIntf(ARet) or IsRefProc(ARet) or
     IsMethodPtr(ARet) or (ARet.Kind = tyRecord) or (FRecDestReg >= 0) or (FIntfDestReg >= 0) then
    Unsupported('property ' + AMethod + ' read through a getter by name, of a type not covered');
  Recv := LowerReceiver(AName, AExpr, AImplicitBase, RecvType);
  if (RecvType = nil) or (RecvType.Kind <> tyClass) or (Recv.Typ <> mtPtr) then
    Unsupported('property ' + AMethod + ' read through a getter by name, on something not an object');
  Mark := FHeld.Count;
  if FOwned then
    { an object a call handed over is given back as soon as the getter has
      returned: upstream's order here, not the end of the statement }
    HoldKind(Dup(Recv), akClass)
  else if (not FNoRecvHold) and not RecvHeld(AName, AExpr, AImplicitBase) then
  begin
    B.Retain(akClass, Dup(Recv));
    HoldForStatement(Recv, RecvType);
  end;
  Ret := OwnedType(ARet, 'result');
  if AVSlot >= 0 then
  begin
    VT := B.Load(mtPtr, Dup(Recv));
    Fn := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(VT, mtPtr),
      B.Imm((AVSlot + 1) * 8, mtPtr)), mtPtr));
    Reg := B.CallInd(B.R(Fn, mtPtr), Ret, [Dup(Recv)]);
  end
  else
    Reg := B.Call(ClassStem(AOwner) + '_' + CodegenMangle(AMethod), Ret, [Dup(Recv)]);
  DropTemps(Mark);
  Result := Narrow(B.R(Reg, Ret), ARet);
  FCallOwned := IsManaged(ARet);
end;

{ A function called as a statement: the reference it returns is dropped. }
procedure TLowerCalls.DiscardResult(AValue: TMirOperand; ADecl: TMethodDecl);
begin
  { a closure nobody takes: its environment's reference }
  if (AValue <> nil) and IsRefProc(ADecl.ResolvedReturnType) then
    B.Release(akClass, B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, AValue, B.Imm(8, mtPtr)),
      mtPtr)), mtPtr));
  if (AValue <> nil) and IsManaged(ADecl.ResolvedReturnType) then
    B.Release(ArcKindOf(ADecl.ResolvedReturnType), AValue);
end;

{ A call through a variable that holds a routine's address.  The arguments
  go as in a direct call; the address is read after them, as upstream has
  it.  nil for a procedure. }
function TLowerCalls.LowerIndirectCall(AProc: TObject; const AName: string;
  AGlobal: Boolean; AArgs: TObjectList; AField: TFieldInfo = nil; APlace: Int = -1): TMirOperand;
var
  PT: TProceduralTypeDesc;
  P: TProcParamInfo;
  Ops, Parts, AO: TObjectList;
  I, Mark, RMark, Reg, Fld, Pass, RDest, Given, IDest: Int;
  RecRet, RecSret, IntfRet: Boolean;
  RLo, RHi: TMirType;
  Op, Callee: TMirOperand;
  Want, Ret: TMirType;
  V: TLocal;
  IsClosure, PinPlain: Boolean;
  MP: TMethodParam;
begin
  Result := nil;
  Given := FCalleeReg;
  FCalleeReg := -1;
  { taken before anything else is lowered: an argument's own call must not
    find it }
  IDest := FIntfDestReg;
  FIntfDestReg := -1;
  if FRecDestReg >= 0 then
    Unsupported('record assigned from a call through ' + AName);
  if not (AProc is TProceduralTypeDesc) then
    Unsupported('indirect call ' + AName);
  PT := TProceduralTypeDesc(AProc);
  { a closure this routine received is called as a method pointer is: the
    routine, with the environment first, kept alive for the call }
  V := nil;
  if PT.IsReference and (not AGlobal) and (AField = nil) and (APlace < 0) then
    V := FindVar(AName);
  { or one kept in a field of Self, a module-level variable or a variable of
    the routine: read where it is }
  IsClosure := PT.IsReference and ((AField <> nil) or AGlobal or (APlace >= 0) or
    ((V <> nil) and IsRefProc(V.Desc) and
     (((not V.ByRef) and (V.Slot = '')) or (V.ByRef and (V.Fields <> '')))));
  { cdecl is this target's own convention (upstream's ForeignDiffers is
    False for System V), so such an address is called as any other }
  if (PT.IsReference and not IsClosure) or
     ((PT.CallingConv <> '') and (PT.CallingConv <> 'cdecl')) or (PT.IsMethodPtr and AGlobal) then
    Unsupported('call through ' + AName + ', which is not a plain routine address');
  if AArgs.Count <> PT.Params.Count then
    Unsupported('call through ' + AName + ' relying on default arguments');
  PinPlain := False;
  for I := 0 to PT.Params.Count - 1 do
    if TProcParamInfo(PT.Params.Items[I]).IsVarParam and
       (TProcParamInfo(PT.Params.Items[I]).TypeDesc <> nil) and
       TProcParamInfo(PT.Params.Items[I]).TypeDesc.IsString() then
      PinPlain := True;
  { a record comes back in a block of the frame of its own, cleared first,
    whatever is being assigned: upstream gives such a call a place of its
    own and copies from it afterwards.  One with counted fields is the
    frame's until the statement or the call it is an argument of is over,
    as the result of any other call is. }
  RecRet := (PT.ReturnType <> nil) and (PT.ReturnType.Kind = tyRecord);
  RecSret := False;
  RDest := -1;
  { an interface comes back in two words of the caller's, whose address
    goes ahead of everything as a record's does; they are cleared before
    the arguments are evaluated.  As upstream. }
  IntfRet := IsIntf(PT.ReturnType);
  if IntfRet <> (IDest >= 0) then
    Unsupported('interface result of a call through ' + AName + ' that is not assigned to a variable');
  if IntfRet then
  begin
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(IDest, mtPtr));
    B.Store(mtPtr, B.Imm(0, mtPtr),
      B.R(B.Binary(moAdd, mtPtr, B.R(IDest, mtPtr), B.Imm(8, mtPtr)), mtPtr));
  end;
  if (PT.ReturnType <> nil) and (KindOf(PT.ReturnType) = vkNone) and (not RecRet) and
     not IntfRet then
    Unsupported('call through ' + AName + ' with a result of type ' + PT.ReturnType.Name);
  if RecRet then
  begin
    RecSret := RecordResultBySret(PT.ReturnType);
    if IsPlainRecord(PT.ReturnType) then
    begin
      Inc(FRecTemps);
      B.AddSlot('rt' + IntToStr(FRecTemps), ((PT.ReturnType.RawSize() + 7) div 8) * 8, 8);
      RDest := B.SlotAddr('rt' + IntToStr(FRecTemps));
    end
    else
    begin
      RDest := NewRecordTemp(PT.ReturnType);
      ReleaseFields(RecordFields(PT.ReturnType), RDest);
    end;
    B.Call('memset', mtVoid, [B.R(RDest, mtPtr), B.Imm(0, mtI64),
      B.Imm(PT.ReturnType.RawSize(), mtI64)]);
  end;
  Ops := TObjectList.Create(False);
  Parts := nil;
  Mark := FHeld.Count;
  RMark := FRecLive.Count;
  try
    { the arguments upstream evaluates ahead of the others go first: see
      LowerCall }
    Parts := TObjectList.Create(True);
    for I := 0 to AArgs.Count - 1 do
      Parts.Add(TObjectList.Create(False));
    for Pass := 0 to 1 do
    for I := 0 to AArgs.Count - 1 do
    begin
      AO := TObjectList(Parts.Items[I]);
      if ArgHoisted(TASTExpr(AArgs.Items[I]), TProcParamInfo(PT.Params.Items[I]).IsVarParam,
           (TProcParamInfo(PT.Params.Items[I]).TypeDesc <> nil) and
           (TProcParamInfo(PT.Params.Items[I]).TypeDesc.Kind = tyOpenArray),
           (TProcParamInfo(PT.Params.Items[I]).TypeDesc <> nil) and
           (TProcParamInfo(PT.Params.Items[I]).TypeDesc.Kind = tyString), PinPlain) <> (Pass = 0) then
        Continue;
      P := TProcParamInfo(PT.Params.Items[I]);
      if P.TypeDesc = nil then
        Unsupported('argument of a kind not covered in a call through ' + AName);
      { a closure, a method pointer, an interface: their two words, as in
        any other call }
      if (not P.IsVarParam) and IsRefProc(P.TypeDesc) then
      begin
        AO.Add(ClosureArgument(TASTExpr(AArgs.Items[I]), AName));
        Continue;
      end;
      if (not P.IsVarParam) and IsMethodPtr(P.TypeDesc) then
      begin
        AO.Add(MethodPtrArgument(TASTExpr(AArgs.Items[I]), AName));
        Continue;
      end;
      if (not P.IsVarParam) and IsIntf(P.TypeDesc) then
      begin
        IntfArgument(TASTExpr(AArgs.Items[I]), P.TypeDesc, AName, AO);
        Continue;
      end;
      if (P.TypeDesc.Kind <> tyRecord) and (KindOf(P.TypeDesc) = vkNone) then
        Unsupported('argument of type ' + P.TypeDesc.Name + ' in a call through ' + AName);
      if P.IsVarParam then
      begin
        { by reference, var or out alike (the type does not say which):
          the variable's address, as in any other call }
        MP := TMethodParam.Create();
        try
          MP.ParamName := 'argument';
          MP.IsVarParam := True;
          MP.ResolvedType := P.TypeDesc;
          AO.Add(AddressArgument(TASTExpr(AArgs.Items[I]), MP, AName));
        finally
          MP.Free();
        end;
        Continue;
      end;
      { a record goes as its address, and the routine called copies it }
      Op := LowerValueOf(TASTExpr(AArgs.Items[I]), P.TypeDesc);
      Want := ValueType(P.TypeDesc, 'argument');
      if Op.Typ <> Want then
        Unsupported('argument conversion in a call through ' + AName);
      if FOwned then
        HoldTemp(Op, TASTExpr(AArgs.Items[I]).ResolvedType)
      else if (P.TypeDesc.Kind = tyString) and
              (TASTExpr(AArgs.Items[I]).ResolvedType <> nil) and
              (TASTExpr(AArgs.Items[I]).ResolvedType.Kind = tyString) and
              PinsStringArg(TASTExpr(AArgs.Items[I]), PinPlain) then
      begin
        B.Retain(akString, Dup(Op));
        HoldTemp(Op, TASTExpr(AArgs.Items[I]).ResolvedType);
      end;
      AO.Add(Op);
    end;
    for I := 0 to Parts.Count - 1 do
      for Pass := 0 to TObjectList(Parts.Items[I]).Count - 1 do
        Ops.Add(TObjectList(Parts.Items[I]).Items[Pass]);
    if PT.IsMethodPtr or IsClosure then
    begin
      { the object goes first, and is kept alive for the call: upstream
        takes a reference to it after the arguments and gives it back when
        the call returns }
      if (APlace >= 0) or (AField <> nil) or
         (IsClosure and (AGlobal or ((V <> nil) and V.ByRef))) then
      begin
        { the two words are a field of Self, or a closure's in a variable.
          The object they name is kept to the end of the statement, as
          upstream keeps it. }
        if APlace >= 0 then
          Fld := APlace
        else if AField <> nil then
          Fld := B.Copy(mtPtr, FieldAddr(SelfValue(), AField))
        else if AGlobal then
          Fld := B.Copy(mtPtr, GlobalAddr(AName))
        else
          Fld := V.Reg;
        Reg := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(Fld, mtPtr), B.Imm(8, mtPtr)), mtPtr));
        B.Retain(akClass, B.R(Reg, mtPtr));
        HoldKindForStatement(B.R(Reg, mtPtr), akClass);
        Ops.Insert(0, B.R(Reg, mtPtr));
        Callee := B.R(B.Load(mtPtr, B.R(Fld, mtPtr)), mtPtr);
      end
      else
      begin
        V := FindVar(AName);
        if (V = nil) or (not (IsMethodPtr(V.Desc) or IsClosure)) or V.ByRef or (V.Slot <> '') then
          Unsupported('indirect call ' + AName);
        Reg := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr));
        B.Retain(akClass, B.R(Reg, mtPtr));
        HoldKind(B.R(Reg, mtPtr), akClass);
        Ops.Insert(0, B.R(Reg, mtPtr));
        Callee := B.R(B.Load(mtPtr, B.R(V.Reg, mtPtr)), mtPtr);
      end;
    end
    else if Given >= 0 then
      { the address an expression gave, worked out before the arguments }
      Callee := B.R(Given, mtPtr)
    else if APlace >= 0 then
      { a routine's address in a field: read once the arguments are ready }
      Callee := B.R(B.Load(mtPtr, B.R(APlace, mtPtr)), mtPtr)
    else if AField <> nil then
      Callee := B.R(B.Load(mtPtr, FieldAddr(SelfValue(), AField)), mtPtr)
    else if AGlobal then
      Callee := B.R(B.Load(mtPtr, GlobalAddr(AName)), mtPtr)
    else
    begin
      V := FindVar(AName);
      if (V = nil) or (V.Desc = nil) or (V.Desc.Kind <> tyProcedural) or IsMethodPtr(V.Desc) then
        Unsupported('indirect call ' + AName);
      Callee := ReadVar(V);
    end;
    Ret := mtVoid;
    if IntfRet then
      Ops.Insert(0, B.R(IDest, mtPtr))
    else if RecSret then
      { the buffer's address ahead of everything, the object included }
      Ops.Insert(0, B.R(RDest, mtPtr))
    else if RecRet then
    begin
      RecordResultWords(PT.ReturnType, RLo, RHi);
      Ret := RecordResultType(RLo);
    end
    else if PT.ReturnType <> nil then
      Ret := OwnedType(PT.ReturnType, 'result');
    Reg := B.CallIndList(Callee, Ret, Ops);
    if RecRet and not RecSret then
      StoreRecordResult(PT.ReturnType, RDest, Reg);
    FlushRecordTemps(RMark);
    DropTemps(Mark);
    if IntfRet then
      Result := B.R(IDest, mtPtr)
    else if RecRet then
      Result := B.R(RDest, mtPtr)
    else if Ret <> mtVoid then
      Result := Narrow(B.R(Reg, Ret), PT.ReturnType);
    FCallOwned := IsManaged(PT.ReturnType);
  finally
    Parts.Free();
    Ops.Free();
  end;
end;

{ The variable of this routine that holds an interface value in the frame:
  a local, or a parameter taken by value.  Such a variable keeps the object
  alive by itself, which is why a call through it needs no reference of its
  own (upstream's RecvNameIsHeld). }
function TLowerCalls.IntfVar(AExpr: TASTExpr; const AName, AWhat: string): TLocal;
var
  N: string;
begin
  N := AName;
  if AExpr <> nil then
  begin
    if not ((AExpr is TIdentExpr) and (not TIdentExpr(AExpr).IsGlobal) and
            (not TIdentExpr(AExpr).IsImplicitSelf)) then
      Unsupported(AWhat + ' that is not a variable of this routine');
    N := TIdentExpr(AExpr).Name;
  end;
  Result := FindVar(N);
  { a const parameter's two words are in the frame too, lent by the caller;
    those of the parent's variable are in the parent's frame; those of an
    interface Result are the caller's }
  if (Result = nil) or (not IsIntf(Result.Desc)) or
     ((Result.Fields = '') and (not Result.IsConst) and (not Result.HasPlace) and
      not (SameText(N, 'Result') and IsIntf(FDecl.ResolvedReturnType))) or not Result.ByRef then
    Unsupported(AWhat + ' that is not a variable of this routine');
end;

{ Where the two words of an interface value are, to read them: the address
  of the object's and the address of the table's.  A variable of this
  routine keeps them in the frame; a module-level variable has a label for
  each; a field has them side by side.  AHeld: the place is a variable of
  this routine that owns its reference, so a call through it needs none of
  its own (upstream's RecvNameIsHeld). }
procedure TLowerCalls.IntfWords(AExpr: TASTExpr; const AName: string; AIsGlobal: Boolean;
  ABase: TFieldInfo; const AWhat: string; out AObj, ATab: Int; out AHeld: Boolean);
var
  V: TLocal;
  Id: TIdentExpr;
  Field: TFieldInfo;
  N: string;
  G: Boolean;
  A: TMirOperand;
begin
  AHeld := False;
  N := AName;
  G := AIsGlobal;
  Field := ABase;
  if AExpr <> nil then
  begin
    if AExpr is TIdentExpr then
    begin
      Id := TIdentExpr(AExpr);
      if Id.IsThreadVar or Id.IsConstant or Id.IsMetaclassRef or (Id.QualifierUnit <> '') then
        Unsupported(AWhat + ' that is not a variable of this routine');
      if Id.IsImplicitSelf then
      begin
        if Id.ImplicitFieldInfo = nil then
          Unsupported(AWhat + ' that is not a variable of this routine');
        Field := TFieldInfo(Id.ImplicitFieldInfo);
      end
      else
      begin
        N := Id.Name;
        G := Id.IsGlobal;
      end;
    end
    else if (AExpr is TFieldAccessExpr) and IsFieldPlace(AExpr) and WeakQuiet(AExpr) then
    begin
      FWeakPlaceOk := True;
      try
        A := FieldPlace(AExpr, AWhat, Field);
      finally
        FWeakPlaceOk := False;
      end;
      if FOwned or (Field = nil) or (not IsIntf(Field.TypeDesc)) or (not A.IsReg) then
        Unsupported(AWhat + ' that is not a variable of this routine');
      if Field.IsWeak then
        AObj := WeakIntfPair(A)
      else
        AObj := A.Reg;
      ATab := B.Binary(moAdd, mtPtr, B.R(AObj, mtPtr), B.Imm(8, mtPtr));
      AHeld := Field.IsWeak;
      Exit;
    end
    else
      Unsupported(AWhat + ' that is not a variable of this routine');
  end;
  if Field <> nil then
  begin
    { a field of Self }
    if (not IsIntf(Field.TypeDesc)) or (FSelfReg < 0) then
      Unsupported(AWhat + ' that is not a variable of this routine');
    A := FieldAddr(SelfValue(), Field);
    if Field.IsWeak then
      AObj := WeakIntfPair(A)
    else
      AObj := B.Copy(mtPtr, A);
    ATab := B.Binary(moAdd, mtPtr, B.R(AObj, mtPtr), B.Imm(8, mtPtr));
    { a weak field's object is held to the statement's end by the read
      itself: a call through it needs no reference of its own }
    AHeld := Field.IsWeak;
    Exit;
  end;
  if G then
  begin
    AObj := B.Copy(mtPtr, GlobalAddr(N + '_obj'));
    ATab := B.Copy(mtPtr, GlobalAddr(N + '_itab'));
    Exit;
  end;
  V := IntfVar(nil, N, AWhat);
  AObj := V.Reg;
  ATab := B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr));
  { Result counts as kept alive by the routine, as upstream has it
    (RecvNameIsHeld) }
  AHeld := ((V.Fields <> '') and not V.Shared) or
    (SameText(N, 'Result') and IsIntf(FDecl.ResolvedReturnType));
end;

{ A chain of fields that runs no code but for the reads of [Weak] places on
  the way, which upstream counts as calls since they go through the
  runtime (_WeakLoad, _WeakLoadIntf): each gives a reference kept to the
  statement's end, so what is read through it is as steady as a field of a
  variable. }
function TLowerCalls.WeakQuiet(AExpr: TASTExpr): Boolean;
var
  FA: TFieldAccessExpr;
begin
  if not ExprMayCall(AExpr) then
    Exit(True);
  if AExpr is TIdentExpr then
    Exit(IsWeakSlotRead(AExpr));
  if not (AExpr is TFieldAccessExpr) then
    Exit(False);
  FA := TFieldAccessExpr(AExpr);
  if FA.IsMethodCall or (FA.PropRead <> nil) or (FA.PropIndexExpr <> nil) or
     (FA.FieldInfo = nil) or FA.IsConstant or (FA.LoweredSubscript <> nil) then
    Exit(False);
  if FA.Base = nil then
    Exit(IsWeakSlotRead(AExpr));
  Result := WeakQuiet(FA.Base);
end;

{ The address of the [Weak] place an expression reads (upstream's
  IsWeakSlotRead): a [Weak] variable of this routine, or a [Weak] field. }
function TLowerCalls.WeakPlace(AExpr: TASTExpr): TMirOperand;
var
  V: TLocal;
  Field: TFieldInfo;
begin
  if (AExpr is TIdentExpr) and (TIdentExpr(AExpr).ImplicitFieldInfo = nil) then
  begin
    V := nil;
    if not TIdentExpr(AExpr).IsGlobal then
      V := FindVar(TIdentExpr(AExpr).Name);
    if (V = nil) or (not V.Weak) or (not V.ByRef) then
      Unsupported('[Weak] variable that is not a local of this routine');
    Exit(B.R(V.Reg, mtPtr));
  end;
  if not IsFieldPlace(AExpr) then
    Unsupported('[Weak] place of a kind not covered');
  FWeakPlaceOk := True;
  try
    Result := FieldPlace(AExpr, '[Weak] field', Field);
  finally
    FWeakPlaceOk := False;
  end;
  if (Field = nil) or not Field.IsWeak then
    Unsupported('[Weak] place of a kind not covered');
end;

{ A [Weak] interface place read: the runtime gives the object, with a
  reference the statement gives back when it ends, and the table that goes
  with it, both nil once the object is gone (_WeakLoadIntf).  They are put
  in two words of the frame, whose address this gives.  As upstream. }
function TLowerCalls.WeakIntfPair(ASlot: TMirOperand): Int;
var
  Sym: string;
  O: Int;
begin
  Sym := 'it.' + IntToStr(B.NewReg());
  B.AddSlot(Sym, 16, 8);
  Result := B.SlotAddr(Sym);
  O := B.Call('_WeakLoadIntf', mtPtr, [ASlot,
    B.R(B.Binary(moAdd, mtPtr, B.R(Result, mtPtr), B.Imm(8, mtPtr)), mtPtr)]);
  B.Store(mtPtr, B.R(O, mtPtr), B.R(Result, mtPtr));
  HoldKindForStatement(B.R(O, mtPtr), akClass);
end;

{ The object behind an interface value, for a cast to a class: the first of
  its two words, borrowed.  What a call returned is in two words of the
  frame, and its reference is given back when the statement ends.  As
  upstream has it. }
function TLowerCalls.IntfObject(AExpr: TASTExpr; const AWhat: string): TMirOperand;
var
  Sym: string;
  Op: TMirOperand;
  WObj, WTab: Int;
  WHeld: Boolean;
begin
  if IsIntfCall(AExpr) then
  begin
    Sym := 'it.' + IntToStr(B.NewReg());
    B.AddSlot(Sym, 16, 8);
    WObj := B.SlotAddr(Sym);
    FIntfDestReg := WObj;
    Op := LowerExpr(AExpr);
    if (FIntfDestReg >= 0) or (not Op.IsReg) or (Op.Reg <> WObj) then
    begin
      FIntfDestReg := -1;
      Unsupported(AWhat + ' from a call of a kind not covered');
    end;
    Result := B.R(B.Load(mtPtr, B.R(WObj, mtPtr)), mtPtr);
    HoldKindForStatement(Dup(Result), akClass);
    FOwned := False;
    Exit;
  end;
  if (AExpr is TFieldAccessExpr) and (TFieldAccessExpr(AExpr).Base <> nil) and
     (TFieldAccessExpr(AExpr).FieldInfo <> nil) and
     IsIntf(TFieldAccessExpr(AExpr).FieldInfo.TypeDesc) and
     (TFieldAccessExpr(AExpr).PropRead = nil) and (not TFieldAccessExpr(AExpr).IsMethodCall) and
     (TFieldAccessExpr(AExpr).PropIndexExpr = nil) and
     (TFieldAccessExpr(AExpr).Base.ResolvedType <> nil) and
     (TFieldAccessExpr(AExpr).Base.ResolvedType.Kind = tyClass) and
     ExprMayCall(TFieldAccessExpr(AExpr).Base) then
  begin
    { a field of an object reached through a call: the object is read
      first, and one the call handed over lasts until the statement ends }
    Op := LowerExpr(TFieldAccessExpr(AExpr).Base);
    if Op.Typ <> mtPtr then
      Unsupported(AWhat + ' that is not a variable of this routine');
    if FOwned then
      HoldForStatement(Dup(Op), TFieldAccessExpr(AExpr).Base.ResolvedType);
    if TFieldAccessExpr(AExpr).FieldInfo.IsWeak then
      Result := B.R(B.Load(mtPtr, B.R(WeakIntfPair(
        FieldAddr(Op, TFieldAccessExpr(AExpr).FieldInfo)), mtPtr)), mtPtr)
    else
      Result := B.R(B.Load(mtPtr, FieldAddr(Op, TFieldAccessExpr(AExpr).FieldInfo)), mtPtr);
    FOwned := False;
    Exit;
  end;
  IntfWords(AExpr, '', False, nil, AWhat, WObj, WTab, WHeld);
  Result := B.R(B.Load(mtPtr, B.R(WObj, mtPtr)), mtPtr);
  FOwned := False;
end;

{ An argument for an interface parameter, two operands added to AOps: the
  object and the table.  nil is neither; an object goes with the table of
  its declared class for the interface, lent as it is; an interface this
  routine can reach lends its two words, and the callee takes its own
  reference. }
procedure TLowerCalls.IntfArgument(AExpr: TASTExpr; AParamType: TTypeDesc; const AName: string;
  AOps: TObjectList);
var
  Sym: string;
  Op: TMirOperand;
  WObj, WTab: Int;
  WHeld: Boolean;
begin
  if AExpr is TNilLiteral then
  begin
    { no object and no table }
    AOps.Add(B.Imm(0, mtPtr));
    AOps.Add(B.Imm(0, mtPtr));
    Exit;
  end;
  if (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyClass) then
  begin
    { an object, with the table of its declared class for this
      interface: lent as it is, upstream takes no reference }
    Sym := '';
    if FEnv <> nil then
      Sym := FEnv.ItabFor(AExpr.ResolvedType, AParamType, FFunc.Name);
    if Sym = '' then
      Unsupported('argument to ' + AName + ' converted to an interface whose table is not certain');
    Op := LowerExpr(AExpr);
    if Op.Typ <> mtPtr then
      Unsupported('argument to ' + AName + ' converted to an interface');
    { one a call made for the occasion is given back when this call
      returns, like any other argument }
    if FOwned then
      HoldTemp(Op, AExpr.ResolvedType);
    AOps.Add(Op);
    AOps.Add(B.R(B.SymAddr(Sym), mtPtr));
    Exit;
  end;
  if not IsIntf(AExpr.ResolvedType) then
    Unsupported('argument to ' + AName + ' converted to an interface');
  if IsIntfCall(AExpr) then
  begin
    { what a call returns: that call writes two words of the frame, which
      are lent as they are; their reference is given back when the call
      this argument is for has returned.  As upstream. }
    Sym := 'it.' + IntToStr(B.NewReg());
    B.AddSlot(Sym, 16, 8);
    WObj := B.SlotAddr(Sym);
    FIntfDestReg := WObj;
    Op := LowerExpr(AExpr);
    if (FIntfDestReg >= 0) or (not Op.IsReg) or (Op.Reg <> WObj) then
    begin
      FIntfDestReg := -1;
      Unsupported('interface argument to ' + AName + ' from a call of a kind not covered');
    end;
    FOwned := False;
    WTab := B.Load(mtPtr, B.R(WObj, mtPtr));
    HoldKind(B.R(WTab, mtPtr), akClass);
    AOps.Add(B.R(WTab, mtPtr));
    AOps.Add(B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(WObj, mtPtr), B.Imm(8, mtPtr)), mtPtr)), mtPtr));
    Exit;
  end;
  IntfWords(AExpr, '', False, nil, 'interface argument to ' + AName, WObj, WTab, WHeld);
  AOps.Add(B.R(B.Load(mtPtr, B.R(WObj, mtPtr)), mtPtr));
  AOps.Add(B.R(B.Load(mtPtr, B.R(WTab, mtPtr)), mtPtr));
end;

{ Recv.Method(Args) where Recv is an interface: the routine's address is
  read from the table the value carries, at the method's place in the
  interface, and the object goes as the receiver.  The arguments are
  evaluated first and the two words read after them, as upstream has it.
  nil for a procedure. }
function TLowerCalls.LowerIntfCall(const AObjName: string; AObjExpr: TASTExpr;
  AIsGlobal: Boolean; AIntf: TTypeDesc; const AMethod: string; AArgs: TObjectList;
  ARet: TTypeDesc; ABase: TFieldInfo = nil): TMirOperand;
var
  Intf: TInterfaceTypeDesc;
  Params, Ops, Parts, AO: TObjectList;
  Pass: Int;
  P: TIntfParamInfo;
  I, Idx, Mark, RMark, N, Obj, Tab, Fn, Reg, WObj, WTab, IDest, RTmp, Dest: Int;
  Held, PinPlain, IntfRet, RecRet, RecSret: Boolean;
  Op, OAData, OAHigh: TMirOperand;
  Ret, RLo, RHi: TMirType;
  MP: TMethodParam;
  Sym: string;
  FK: TMirArcKind;
  FOfs: Int;
begin
  Result := nil;
  { taken before anything else is lowered: an argument's own call must not
    find it }
  IDest := FIntfDestReg;
  FIntfDestReg := -1;
  Dest := FRecDestReg;
  FRecDestReg := -1;
  RecRet := (ARet <> nil) and (ARet.Kind = tyRecord);
  RecSret := False;
  if (Dest >= 0) and not RecRet then
    Unsupported('record assigned from a call through an interface that does not return one');
  if not (AIntf is TInterfaceTypeDesc) then
    Unsupported('interface call ' + AMethod + ' on something that is not a variable of this routine');
  Intf := TInterfaceTypeDesc(AIntf);
  Idx := Intf.MethodIndex(AMethod);
  if Idx < 0 then
    Unsupported('interface call to unknown method ' + AMethod);
  Params := Intf.MethodParams(Idx);
  N := 0;
  if AArgs <> nil then
    N := AArgs.Count;
  if ((Params = nil) and (N > 0)) or ((Params <> nil) and (Params.Count <> N)) then
    Unsupported('interface call ' + AMethod + ' whose parameters are not known');
  Ret := mtVoid;
  IntfRet := IsIntf(ARet);
  if IntfRet <> (IDest >= 0) then
    Unsupported('interface result of the interface call ' + AMethod + ' that is not assigned to a variable');
  if RecRet then
  begin
    { A record comes back in a place of the caller's: the variable being
      assigned, or a block of the frame.  What the place held goes first,
      before the arguments are evaluated; one that comes through a buffer
      is cleared after them, just before the call.  As upstream has it. }
    { on what a call returns, only into a block of the frame: the order
      of the two against a variable's old content was not looked at }
    if (AObjExpr <> nil) and IsIntfCall(AObjExpr) and (Dest >= 0) then
      Unsupported('interface call ' + AMethod + ' with a record result, on what a call returns');
    RecSret := RecordResultBySret(ARet);
    if (Dest < 0) and not IsPlainRecord(ARet) then
      Dest := NewRecordTemp(ARet);
    if Dest < 0 then
    begin
      Inc(FRecTemps);
      Sym := 'rt' + IntToStr(FRecTemps);
      B.AddSlot(Sym, ((ARet.RawSize() + 7) div 8) * 8, 8);
      Dest := B.SlotAddr(Sym);
    end;
    if not IsPlainRecord(ARet) then
    begin
      { given up and cleared: an argument that reads the place finds it
        empty, as in upstream's build }
      Sym := RecordFields(ARet);
      ReleaseFields(Sym, Dest);
      for I := 0 to MirFieldCount(Sym) - 1 do
      begin
        MirFieldAt(Sym, I, FK, FOfs);
        B.Store(mtPtr, B.Imm(0, mtPtr),
          B.R(B.Binary(moAdd, mtPtr, B.R(Dest, mtPtr), B.Imm(FOfs, mtPtr)), mtPtr));
      end;
    end;
    if not RecSret then
    begin
      RecordResultWords(ARet, RLo, RHi);
      Ret := RecordResultType(RLo);
    end;
  end
  else if (ARet <> nil) and not IntfRet then
  begin
    if KindOf(ARet) = vkNone then
      Unsupported('interface call ' + AMethod + ' with a result of type ' + ARet.Name);
    Ret := OwnedType(ARet, 'result');
  end;
  PinPlain := False;
  for I := 0 to N - 1 do
    if TIntfParamInfo(Params.Items[I]).IsVar then
      PinPlain := True;
  Ops := TObjectList.Create(False);
  Parts := nil;
  Mark := FHeld.Count;
  { a record an argument's call returns is given up when this call returns }
  RMark := FRecLive.Count;
  try
    RTmp := -1;
    if (AObjExpr <> nil) and IsIntfCall(AObjExpr) then
    begin
      { the receiver is what a call returns: that call first, into two
        words of the frame, which hold its reference until this call has
        returned.  As upstream, which keeps them on the stack. }
      Sym := 'it.' + IntToStr(B.NewReg());
      B.AddSlot(Sym, 16, 8);
      RTmp := B.SlotAddr(Sym);
      FIntfDestReg := RTmp;
      Op := LowerExpr(AObjExpr);
      if (FIntfDestReg >= 0) or (not Op.IsReg) or (Op.Reg <> RTmp) then
      begin
        FIntfDestReg := -1;
        Unsupported('interface call ' + AMethod + ' on a call of a kind not covered');
      end;
      FOwned := False;
    end;
    if IntfRet then
    begin
      { the two words the method writes, cleared before the arguments are
        evaluated, as upstream has it }
      B.Store(mtPtr, B.Imm(0, mtPtr), B.R(IDest, mtPtr));
      B.Store(mtPtr, B.Imm(0, mtPtr),
        B.R(B.Binary(moAdd, mtPtr, B.R(IDest, mtPtr), B.Imm(8, mtPtr)), mtPtr));
    end;
    { the arguments upstream evaluates ahead of the others go first: see
      LowerCall }
    Parts := TObjectList.Create(True);
    for I := 0 to N - 1 do
      Parts.Add(TObjectList.Create(False));
    for Pass := 0 to 1 do
    for I := 0 to N - 1 do
    begin
      AO := TObjectList(Parts.Items[I]);
      if ArgHoisted(TASTExpr(AArgs.Items[I]), TIntfParamInfo(Params.Items[I]).IsVar,
           TIntfParamInfo(Params.Items[I]).IsOpenArray,
           (TASTExpr(AArgs.Items[I]).ResolvedType <> nil) and
           (TASTExpr(AArgs.Items[I]).ResolvedType.Kind = tyString), PinPlain) <> (Pass = 0) then
        Continue;
      P := TIntfParamInfo(Params.Items[I]);
      if P.TypeDesc = nil then
        Unsupported('argument of a kind not covered in the interface call ' + AMethod);
      if P.IsOpenArray then
      begin
        { two words, as in a direct call }
        if P.IsVar or not (P.TypeDesc is TOpenArrayTypeDesc) then
          Unsupported('argument of a kind not covered in the interface call ' + AMethod);
        OpenArrayArgumentOf(TASTExpr(AArgs.Items[I]), P.TypeDesc, AMethod, OAData, OAHigh);
        AO.Add(OAData);
        AO.Add(OAHigh);
        Continue;
      end;
      if (not P.IsVar) and IsRefProc(P.TypeDesc) then
      begin
        AO.Add(ClosureArgument(TASTExpr(AArgs.Items[I]), AMethod));
        Continue;
      end;
      if (not P.IsVar) and IsMethodPtr(P.TypeDesc) then
      begin
        AO.Add(MethodPtrArgument(TASTExpr(AArgs.Items[I]), AMethod));
        Continue;
      end;
      if (not P.IsVar) and IsIntf(P.TypeDesc) then
      begin
        { two arguments one after the other }
        IntfArgument(TASTExpr(AArgs.Items[I]), P.TypeDesc, AMethod, AO);
        Continue;
      end;
      if (KindOf(P.TypeDesc) = vkNone) and (P.TypeDesc.Kind <> tyRecord) then
        Unsupported('argument of a kind not covered in the interface call ' + AMethod);
      if P.IsVar then
      begin
        { by reference: the variable's address, as in any other call }
        MP := TMethodParam.Create();
        try
          MP.ParamName := 'argument';
          MP.IsVarParam := True;
          MP.ResolvedType := P.TypeDesc;
          AO.Add(AddressArgument(TASTExpr(AArgs.Items[I]), MP, AMethod));
        finally
          MP.Free();
        end;
        Continue;
      end;
      { a record by its address, a float at the parameter's width, as in
        any other call }
      Op := LowerValueOf(TASTExpr(AArgs.Items[I]), P.TypeDesc);
      if Op.Typ <> ValueType(P.TypeDesc, 'argument') then
        Unsupported('argument conversion in the interface call ' + AMethod);
      if FOwned then
        HoldTemp(Op, TASTExpr(AArgs.Items[I]).ResolvedType)
      else if (TASTExpr(AArgs.Items[I]).ResolvedType <> nil) and
              (TASTExpr(AArgs.Items[I]).ResolvedType.Kind = tyString) and
              PinsStringArg(TASTExpr(AArgs.Items[I]), PinPlain) then
      begin
        { the method's own parameters are not known here: a string that
          can change under the call gets a reference for it }
        B.Retain(akString, Dup(Op));
        HoldTemp(Op, TASTExpr(AArgs.Items[I]).ResolvedType);
      end;
      AO.Add(Op);
    end;
    for I := 0 to Parts.Count - 1 do
      for Pass := 0 to TObjectList(Parts.Items[I]).Count - 1 do
        Ops.Add(TObjectList(Parts.Items[I]).Items[Pass]);
    if RTmp >= 0 then
    begin
      Obj := B.Load(mtPtr, B.R(RTmp, mtPtr));
      Tab := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(RTmp, mtPtr), B.Imm(8, mtPtr)), mtPtr));
      { given back when this call has returned, after the arguments }
      HoldKind(B.R(Obj, mtPtr), akClass);
      Held := True;
    end
    else
    begin
      FWeakIntfOk := True;
      try
        IntfWords(AObjExpr, AObjName, AIsGlobal, ABase,
          'interface call ' + AMethod + ' on something', WObj, WTab, Held);
      finally
        FWeakIntfOk := False;
      end;
      Obj := B.Load(mtPtr, B.R(WObj, mtPtr));
      Tab := B.Load(mtPtr, B.R(WTab, mtPtr));
    end;
    if RecRet then
    begin
      { upstream takes no reference to the receiver for a call that
        returns a record }
      Held := True;
      if RecSret then
        B.Call('memset', mtVoid, [B.R(Dest, mtPtr), B.Imm(0, mtI64),
          B.Imm(ARet.RawSize(), mtI64)]);
    end;
    if not Held then
    begin
      { nothing of this routine's keeps the object alive: it gets a
        reference, which upstream gives back when the statement ends (the
        call may give the place another object) }
      B.Retain(akClass, B.R(Obj, mtPtr));
      HoldKindForStatement(B.R(Obj, mtPtr), akClass);
    end;
    if Idx = 0 then
      Fn := B.Load(mtPtr, B.R(Tab, mtPtr))
    else
      Fn := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(Tab, mtPtr), B.Imm(Idx * 8, mtPtr)), mtPtr));
    Ops.Insert(0, B.R(Obj, mtPtr));
    { the place of an interface result goes ahead of the receiver }
    if IntfRet then
      Ops.Insert(0, B.R(IDest, mtPtr));
    if RecSret then
      Ops.Insert(0, B.R(Dest, mtPtr));
    Reg := B.CallIndList(B.R(Fn, mtPtr), Ret, Ops);
    if RecRet and not RecSret then
      StoreRecordResult(ARet, Dest, Reg);
    FlushRecordTemps(RMark);
    DropTemps(Mark);
    if IntfRet then
      { the address of the two words, for what asked }
      Result := B.R(IDest, mtPtr)
    else if RecRet then
      { a record's value is its address }
      Result := B.R(Dest, mtPtr)
    else if Ret <> mtVoid then
      Result := Narrow(B.R(Reg, Ret), ARet);
    FCallOwned := IsManaged(ARet);
    FCallFresh := False;
  finally
    Parts.Free();
    Ops.Free();
  end;
end;

{ An argument for a 'procedure of object' parameter: the address of two
  words, the routine's address and the object.  @Obj.Method builds them in
  a block of the frame, the object borrowed; a variable of this routine
  that holds such a value gives its own. }
{ Whether upstream evaluates an argument ahead of the others (EmitArgHoist):
  see LowerCall.  AStrParam: the parameter takes a string by value or const. }
function TLowerCalls.ArgHoisted(AArg: TASTExpr; AByRef, AOpen, AStrParam,
  APinPlain: Boolean): Boolean;
var
  T: TTypeDesc;
  IE: TIdentExpr;
begin
  Result := False;
  if AOpen and IsOALitBlock(AArg) then
    Exit(True);
  T := AArg.ResolvedType;
  if AByRef or (T = nil) then
    Exit;
  if T.Kind = tyRecord then
  begin
    if (AArg is TFuncCallExpr) and
       ((TFuncCallExpr(AArg).ResolvedDecl <> nil) or
        (TFuncCallExpr(AArg).IsIndirectCall and (TFuncCallExpr(AArg).ResolvedProcType <> nil))) then
      Exit(True);
    if (AArg is TMethodCallExpr) and not TMethodCallExpr(AArg).IsConstructorCall then
      Exit(True);
    if (AArg is TFieldAccessExpr) and (TFieldAccessExpr(AArg).PropRead <> nil) and
       (TFieldAccessExpr(AArg).PropReadDecl <> nil) and
       (TFieldAccessExpr(AArg).PropIndexExpr = nil) then
      Exit(True);
  end;
  if IsBigSet(T) and (AArg is TFuncCallExpr) and (TFuncCallExpr(AArg).ResolvedDecl <> nil) then
    Exit(True);
  if T.Kind = tyInterface then
  begin
    if (AArg is TFuncCallExpr) and
       ((TFuncCallExpr(AArg).ResolvedDecl <> nil) or
        (TFuncCallExpr(AArg).IsIndirectCall and (TFuncCallExpr(AArg).ResolvedProcType <> nil))) then
      Exit(True);
    if IsProcFieldCallExpr(AArg) or (AArg is TAsExpr) or IsFoldedPropSubscript(AArg) or
       ((AArg is TMethodCallExpr) and (TMethodCallExpr(AArg).ResolvedClassType <> nil)) or
       (AArg is TIndirectFuncCallExpr) or
       ((AArg is TInheritedCallExpr) and (TInheritedCallExpr(AArg).ResolvedMethod <> nil)) or
       ((AArg is TFieldAccessExpr) and
        (TFieldAccessExpr(AArg).IsClassVarRead or TFieldAccessExpr(AArg).IsStaticPropGet or
         ((TFieldAccessExpr(AArg).PropRead <> nil) and
          (TFieldAccessExpr(AArg).PropReadDecl <> nil)))) then
      Exit(True);
  end;
  if (T.Kind = tyClass) and ArcExprOwnsRef(AArg) then
    Exit(True);
  if (T.Kind = tyDynArray) and (not AOpen) and ArcExprOwnsRef(AArg) then
    Exit(True);
  if not AStrParam then
    Exit;
  { upstream's ConstStrShape: all but what it only borrows }
  if AArg is TStringLiteral then
    Exit;
  if AArg is TIdentExpr then
  begin
    IE := TIdentExpr(AArg);
    if IE.IsImplicitSelfMethod then
      Exit(True);
    if IE.IsConstant then
      Exit;
  end;
  Result := PinsStringArg(AArg, APinPlain);
end;

{ An argument for an open-array parameter: two operands, where the elements
  start and the last index.
    [A, B, C]: the elements go in a block of the frame (upstream makes room
      for them on the stack), each at its type's width.  An element a call
      made is held until the call this argument is for has returned, as any
      argument is.
    an open array this routine received: its own two words.
    a dynamic array: its elements, and its length less one.
  The elements are evaluated where the argument stands among the others. }
procedure TLowerCalls.OpenArrayArgument(AExpr: TASTExpr; AParam: TMethodParam;
  const AName: string; out AData, AHigh: TMirOperand);
begin
  OpenArrayArgumentOf(AExpr, AParam.ResolvedType, AName, AData, AHigh);
end;

procedure TLowerCalls.OpenArrayArgumentOf(AExpr: TASTExpr; AOpenType: TTypeDesc;
  const AName: string; out AData, AHigh: TMirOperand);
var
  Lit: TArrayLiteralExpr;
  Elem: TTypeDesc;
  I, A, Size: Int;
  Slot: string;
  Op, P: TMirOperand;
  V: TLocal;
  ArrT: TTypeDesc;
begin
  if not (AOpenType is TOpenArrayTypeDesc) then
    Unsupported('open-array argument to ' + AName + ' of a kind not covered');
  Elem := TOpenArrayTypeDesc(AOpenType).ElementType;
  if not OpenElemReached(Elem) then
    Unsupported('open-array argument to ' + AName + ' of a kind not covered');
  if AExpr is TArrayLiteralExpr then
  begin
    Lit := TArrayLiteralExpr(AExpr);
    { a list of objects or pointers written at the call is not covered:
      only one received or held in a dynamic array is passed on }
    if (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyDynArray) then
    begin
      { a list of records: the semantic pass types it as a dynamic array,
        and upstream makes one, fills it and passes its elements.  It is
        given back when the call has returned.  (Upstream gives it back
        only when the list is the call's one argument, and loses it
        otherwise: that loss is not reproduced.) }
      if Lit.IsConstArray or (ElemTypeOf(AExpr.ResolvedType) <> Elem) then
        Unsupported('open-array argument to ' + AName + ' of a kind not covered');
      if not IsPlainRecord(Elem) then
      begin
        { a list of anything else typed so (one written in a call through
          an interface): the dynamic array it stands for, made as any
          other and kept until the statement ends.  As upstream. }
        Op := LowerDynLiteral(Lit);
        A := B.Copy(mtPtr, Op);
        HoldForStatement(B.R(A, mtPtr), AExpr.ResolvedType);
        FOwned := False;
        AData := B.R(A, mtPtr);
        AHigh := B.Imm(Lit.Elements.Count - 1, mtI64);
        Exit;
      end;
      Size := Elem.RawSize();
      A := B.Call('_DynArraySetLength', mtPtr, [B.Imm(0, mtPtr),
        B.Imm(Lit.Elements.Count, mtI64), B.Imm(Size, mtI64)]);
      HoldTemp(B.R(A, mtPtr), AExpr.ResolvedType);
      for I := 0 to Lit.Elements.Count - 1 do
      begin
        Op := LowerValueOf(TASTExpr(Lit.Elements.Items[I]), Elem);
        if (Op.Typ <> mtPtr) or FOwned then
          Unsupported('open-array argument to ' + AName + ' with an element of another type');
        StoreAt(B.R(B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(I * Size, mtPtr)), mtPtr),
          Elem, Op, False, True, 'element');
      end;
      AData := B.R(A, mtPtr);
      AHigh := B.Imm(Lit.Elements.Count - 1, mtI64);
      Exit;
    end;
    if Lit.IsConstArray or
       not (OpenElemCovered(Elem) or (Elem.Kind = tyClass) or (KindOf(Elem) in [vkFloat, vkF32])) then
      Unsupported('open-array argument to ' + AName + ' of a kind not covered');
    Size := Elem.RawSize();
    Inc(FRecTemps);
    Slot := 'oa' + IntToStr(FRecTemps);
    I := ((Lit.Elements.Count * Size + 7) div 8) * 8;
    if I < 8 then
      I := 8;
    B.AddSlot(Slot, I, 8);
    A := B.SlotAddr(Slot);
    for I := 0 to Lit.Elements.Count - 1 do
    begin
      Op := LowerValueOf(TASTExpr(Lit.Elements.Items[I]), Elem);
      if Op.Typ <> ValueType(Elem, 'element') then
        Unsupported('open-array argument to ' + AName + ' with an element of another type');
      if FOwned then
      begin
        { an object made for the list lives to the end of the statement,
          where what was made last is given back first (upstream's
          DeferNativeRelease) }
        if Elem.Kind = tyClass then
          HoldForStatement(Op, Elem)
        else
          HoldTemp(Op, Elem);
      end;
      { the list borrows what it holds }
      StoreAt(B.R(B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(I * Size, mtPtr)), mtPtr),
        Elem, Dup(Op), False, True, 'element');
    end;
    AData := B.R(A, mtPtr);
    AHigh := B.Imm(Lit.Elements.Count - 1, mtI64);
    Exit;
  end;
  if (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyOpenArray) then
  begin
    if TOpenArrayTypeDesc(AExpr.ResolvedType).ElementType <> Elem then
      Unsupported('open-array argument to ' + AName + ' with elements of another type');
    V := OpenArrayVar(AExpr);
    AData := B.R(V.Reg, mtPtr);
    AHigh := B.R(V.High, mtI64);
    Exit;
  end;
  if (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyDynArray) and
     (ElemTypeOf(AExpr.ResolvedType) = Elem) then
  begin
    P := LowerExpr(AExpr);
    if P.Typ <> mtPtr then
      Unsupported('open-array argument to ' + AName + ' of a kind not covered');
    if FOwned then
      HoldTemp(P, AExpr.ResolvedType);
    AData := P;
    AHigh := B.R(B.Binary(moSub, mtI64,
      B.R(B.Call('_DynArrayLength', mtI64, [Dup(P)]), mtI64), B.Imm(1, mtI64)), mtI64);
    Exit;
  end;
  if (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyStaticArray) and
     (ElemTypeOf(AExpr.ResolvedType) = Elem) and
     ((AExpr is TIdentExpr) or (AExpr is TFieldAccessExpr)) then
  begin
    { an array of fixed size: where it is, and its last index counted
      from nought }
    P := ArrayStorage(AExpr, ArrT);
    if (ArrT = nil) or (ArrT.Kind <> tyStaticArray) or (ElemTypeOf(ArrT) <> Elem) then
      Unsupported('open-array argument to ' + AName + ' of a kind not covered');
    AData := P;
    AHigh := B.Imm(TStaticArrayTypeDesc(ArrT).HighBound - TStaticArrayTypeDesc(ArrT).LowBound,
      mtI64);
    Exit;
  end;
  Unsupported('open-array argument to ' + AName + ' of a kind not covered');
end;

{ A closure written where it is passed: the two words the semantic pass set
  aside for it get the routine it was lifted to and the environment of the
  routine it is written in, or nil when it shares nothing with it; what the
  words held gives its reference back first, and the environment gets one,
  as upstream has it.  The call gets the address of the two words. }
function TLowerCalls.ClosureArgument(AExpr: TASTExpr; const AName: string): TMirOperand;
var
  AME: TAnonMethodExpr;
  V: TLocal;
  Slot: Int;
begin
  if AExpr is TNilLiteral then
  begin
    { no closure: two clear words of the frame, as upstream has it }
    Inc(FRecTemps);
    B.AddSlot('ct' + IntToStr(FRecTemps), 16, 8);
    Result := B.R(B.SlotAddr('ct' + IntToStr(FRecTemps)), mtPtr);
    B.Store(mtPtr, B.Imm(0, mtPtr), Dup(Result));
    B.Store(mtPtr, B.Imm(0, mtPtr),
      B.R(B.Binary(moAdd, mtPtr, Dup(Result), B.Imm(8, mtPtr)), mtPtr));
    Exit;
  end;
  if not (AExpr is TAnonMethodExpr) then
  begin
    { a closure kept somewhere, passed on: where its two words are.  One a
      call returned keeps its environment to the end of the statement. }
    Result := ClosurePlace(AExpr, 'closure argument to ' + AName + ' that is not written there');
    if FOwned then
    begin
      HoldEnv(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, Dup(Result), B.Imm(8, mtPtr)), mtPtr)));
      FOwned := False;
    end;
    Exit;
  end;
  AME := TAnonMethodExpr(AExpr);
  if AME.ValueSlotName = '' then
    Unsupported('closure argument to ' + AName + ' with no place set aside for it');
  V := FindVar(AME.ValueSlotName);
  if (V = nil) and (FSection <> nil) then
  begin
    { no routine to keep the two words: upstream has them at module level }
    Slot := B.Copy(mtPtr, GlobalAddr(AME.ValueSlotName));
    FillClosure(Slot, AME, AName);
    Exit(B.R(Slot, mtPtr));
  end;
  if (V = nil) or (not IsRefProc(V.Desc)) or (not V.ByRef) or (V.Fields = '') then
    Unsupported('closure argument to ' + AName + ' whose place ' + AME.ValueSlotName +
      ' is not a variable of this routine');
  FillClosure(V.Reg, AME, AName);
  Result := B.R(V.Reg, mtPtr);
end;

{ Where the two words of a closure are kept: a variable of the routine, the
  routine's copy of one it received, a field, a module-level variable. }
function TLowerCalls.ClosurePlace(AExpr: TASTExpr; const AWhat: string): TMirOperand;
var
  Id: TIdentExpr;
  V: TLocal;
  Field: TFieldInfo;
begin
  Result := nil;
  if not IsRefProc(AExpr.ResolvedType) then
    Unsupported(AWhat);
  if (AExpr is TFuncCallExpr) or (AExpr is TMethodCallExpr) or IsGetterRead(AExpr) then
  begin
    { what a call returned: two words of the frame that own the
      environment's reference (FOwned says so) }
    FClosCall := False;
    Result := LowerExpr(AExpr);
    if (not FClosCall) or (Result = nil) then
      Unsupported(AWhat);
    FClosCall := False;
    FOwned := True;
    Exit;
  end;
  if AExpr is TIdentExpr then
  begin
    Id := TIdentExpr(AExpr);
    if Id.IsImplicitSelf then
    begin
      Result := FieldPlace(AExpr, AWhat, Field);
      FOwned := False;
      Exit;
    end;
    if IsGlobalPlace(AExpr) then
    begin
      FOwned := False;
      Exit(GlobalAddr(Id.Name));
    end;
    V := FindVar(Id.Name);
    if (V = nil) or Id.IsGlobal or Id.IsImplicitSelfMethod or Id.IsConstant or
       (Id.QualifierUnit <> '') or (not IsRefProc(V.Desc)) or
       not (((not V.ByRef) and (V.Slot = '')) or (V.ByRef and (V.Fields <> '')) or
            (V.ByRef and V.RefParam)) then
      Unsupported(AWhat);
    FOwned := False;
    Exit(B.R(V.Reg, mtPtr));
  end;
  if AExpr is TFieldAccessExpr then
  begin
    Result := FieldPlace(AExpr, AWhat, Field);
    FOwned := False;
    Exit;
  end;
  if (AExpr is TStringSubscriptExpr) and (TStringSubscriptExpr(AExpr).StrExpr.ResolvedType <> nil) and
     (TStringSubscriptExpr(AExpr).StrExpr.ResolvedType.Kind = tyOpenArray) then
  begin
    { an element of an open array the routine received: the caller's }
    Result := LowerExpr(AExpr);
    if FOwned or (Result = nil) or (Result.Typ <> mtPtr) then
      Unsupported(AWhat);
    FOwned := False;
    Exit;
  end;
  if (AExpr is TDerefExpr) and (TDerefExpr(AExpr).Expr.ResolvedType <> nil) and
     (TDerefExpr(AExpr).Expr.ResolvedType.Kind = tyPointer) then
  begin
    { P^: the two words are where the pointer points }
    Result := LowerExpr(TDerefExpr(AExpr).Expr);
    if FOwned or (Result = nil) or (Result.Typ <> mtPtr) then
      Unsupported(AWhat);
    FOwned := False;
    Exit;
  end;
  Unsupported(AWhat);
end;

{ A closure written in the program, put in the two words at ADest: what the
  words held gives its reference back, then they get the routine the closure
  was lifted to and the environment of the routine it is written in (which
  gets a reference), or nil when it shares nothing with it.  As upstream. }
procedure TLowerCalls.FillClosure(ADest: Int; AME: TAnonMethodExpr; const AName: string);
var
  MD: TMethodDecl;
  Env: TMirOperand;
  Second, Old: Int;
  Sym: string;
begin
  MD := TMethodDecl(AME.LiftedDecl);
  if (MD = nil) or (not MD.IsAnonThunk) or
     (not EnvCovered(MD)) or
     ((MD.EnvCaptured <> nil) and (MD.EnvSlotName = '') and (FEnvSlot = '')) or
     { a closure written inside a closure shares the routine's variables
       and no others (upstream refuses the rest): it runs with the
       environment the outer one was handed, which the semantic pass
       names by the outer one's parameter }
     ((MD.EnvSlotName <> '') and FDecl.IsAnonThunk and
      not (SameText(MD.EnvSlotName, '__env') and (FEnvReg >= 0) and (MD.EnvCaptured <> nil) and
           (MD.EnvType = FDecl.EnvType))) or
     ((MD.EnvSlotName <> '') and (not FDecl.IsAnonThunk) and (FDecl.BlockEnvTypes = nil)) then
    Unsupported('closure argument to ' + AName + ' of a kind not covered');
  Sym := MirRoutineSymbol(MD);
  if (FEnv = nil) or not FEnv.HasSymbol(Sym) then
    Unsupported('closure ' + Sym + ', which upstream did not emit');
  Second := B.Binary(moAdd, mtPtr, B.R(ADest, mtPtr), B.Imm(8, mtPtr));
  { what the words held gives its reference back last, once they hold the
    closure }
  Old := B.Load(mtPtr, B.R(Second, mtPtr));
  B.Store(mtPtr, B.R(B.SymAddr(Sym), mtPtr), B.R(ADest, mtPtr));
  if MD.EnvCaptured <> nil then
  begin
    { the routine's environment, or the one its block has at this turn }
    if (MD.EnvSlotName <> '') and FDecl.IsAnonThunk then
      Env := B.R(FEnvReg, mtPtr)
    else if MD.EnvSlotName <> '' then
      Env := SlotValue('l.' + MD.EnvSlotName)
    else
      Env := SlotValue(FEnvSlot);
    B.Store(mtPtr, Env, B.R(Second, mtPtr));
    B.Retain(akClass, Dup(Env));
  end
  else
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(Second, mtPtr));
  B.Release(akClass, B.R(Old, mtPtr));
end;

{ The two words at ADest get a closure: nil, one written there, or a copy of
  one kept elsewhere.  A copy gives the environment a reference before what
  the words held gives its own back.  One written there goes straight into
  a variable; into a field it goes by the two words the semantic pass set
  aside for it (AViaSlot), as upstream has it. }
procedure TLowerCalls.HoldEnv(AEnv: Int);
begin
  HoldKindForStatement(B.R(AEnv, mtPtr), akClass);
end;

{ Obj.Field(Args), the field a closure: the field's place is taken before
  the arguments, and the object is not kept for the call.  As upstream. }
function TLowerCalls.ProcFieldCall(const AObj: string; AExpr: TASTExpr; ABase: TFieldInfo;
  AGlobal: Boolean; AField: TFieldInfo; const AName: string; AArgs: TObjectList): TMirOperand;
var
  Recv: TMirOperand;
  RecvType: TTypeDesc;
  Place: Int;
begin
  if (AField = nil) or (AField.TypeDesc = nil) or (AField.TypeDesc.Kind <> tyProcedural) then
    Unsupported('method call ' + AName + ' of a kind not covered');
  Recv := LowerReceiver(AObj, AExpr, ABase, RecvType, GlobalKind(AGlobal, False));
  { a record's field is called where the record is; a record a call
    returned is not covered }
  if FRecvRecord and FOwned then
    Unsupported('call through a closure of something that is not a borrowed object');
  { an object a call returned is kept until the statement ends, as upstream
    keeps it; a 'procedure of object' field is called as a closure is: its
    object gets a reference for the call }
  if FOwned then
    HoldForStatement(Recv, RecvType);
  Place := B.Copy(mtPtr, FieldAddr(Recv, AField));
  Result := LowerIndirectCall(AField.TypeDesc, AName, False, AArgs, nil, Place);
end;

{ AMode: 0 a variable, 1 a field named bare in a method, 2 a field of
  something written.  They differ in upstream, and so here. }
procedure TLowerCalls.AssignClosure(ADest: Int; AExpr: TASTExpr; AMode: Int);
var
  S: TMirOperand;
  SR, S8, D8, Old: Int;
begin
  if (AExpr is TFuncCallExpr) or (AExpr is TMethodCallExpr) or IsGetterRead(AExpr) then
  begin
    { what a call returned owns its environment's reference }
    S := ClosurePlace(AExpr, 'closure assigned from a call of a kind not covered');
    FOwned := False;
    SR := B.Copy(mtPtr, S);
    S8 := B.Binary(moAdd, mtPtr, B.R(SR, mtPtr), B.Imm(8, mtPtr));
    D8 := B.Binary(moAdd, mtPtr, B.R(ADest, mtPtr), B.Imm(8, mtPtr));
    if AMode = 1 then
    begin
      { copied as from a variable, and given up when the statement ends }
      HoldEnv(B.Load(mtPtr, B.R(S8, mtPtr)));
      B.Retain(akClass, B.R(B.Load(mtPtr, B.R(S8, mtPtr)), mtPtr));
      Old := B.Load(mtPtr, B.R(D8, mtPtr));
      B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(SR, mtPtr)), mtPtr), B.R(ADest, mtPtr));
      B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(S8, mtPtr)), mtPtr), B.R(D8, mtPtr));
      B.Release(akClass, B.R(Old, mtPtr));
      Exit;
    end;
    if AMode = 2 then
    begin
      { what the field held is released once the field has its new
        closure }
      Old := B.Load(mtPtr, B.R(D8, mtPtr));
      B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(SR, mtPtr)), mtPtr), B.R(ADest, mtPtr));
      B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(S8, mtPtr)), mtPtr), B.R(D8, mtPtr));
      B.Release(akClass, B.R(Old, mtPtr));
      Exit;
    end;
    Old := B.Load(mtPtr, B.R(D8, mtPtr));
    B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(SR, mtPtr)), mtPtr), B.R(ADest, mtPtr));
    B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(S8, mtPtr)), mtPtr), B.R(D8, mtPtr));
    B.Release(akClass, B.R(Old, mtPtr));
    Exit;
  end;
  if AExpr is TNilLiteral then
  begin
    D8 := B.Binary(moAdd, mtPtr, B.R(ADest, mtPtr), B.Imm(8, mtPtr));
    Old := B.Load(mtPtr, B.R(D8, mtPtr));
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(ADest, mtPtr));
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(D8, mtPtr));
    B.Release(akClass, B.R(Old, mtPtr));
    Exit;
  end;
  if (AExpr is TAnonMethodExpr) and (AMode = 0) then
  begin
    FillClosure(ADest, TAnonMethodExpr(AExpr), 'an assignment');
    Exit;
  end;
  if FClosPre <> nil then
  begin
    { taken before the place was, by the statement }
    S := FClosPre;
    FClosPre := nil;
  end
  else if AExpr is TAnonMethodExpr then
    S := ClosureArgument(AExpr, 'an assignment')
  else
    S := ClosurePlace(AExpr, 'closure assigned from something that is not a variable or a field');
  SR := B.Copy(mtPtr, S);
  S8 := B.Binary(moAdd, mtPtr, B.R(SR, mtPtr), B.Imm(8, mtPtr));
  B.Retain(akClass, B.R(B.Load(mtPtr, B.R(S8, mtPtr)), mtPtr));
  D8 := B.Binary(moAdd, mtPtr, B.R(ADest, mtPtr), B.Imm(8, mtPtr));
  Old := B.Load(mtPtr, B.R(D8, mtPtr));
  B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(SR, mtPtr)), mtPtr), B.R(ADest, mtPtr));
  B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(S8, mtPtr)), mtPtr), B.R(D8, mtPtr));
  B.Release(akClass, B.R(Old, mtPtr));
end;

{ Supports(Obj, IIntf, Dest): whether the object's class implements the
  interface, and when it does Dest gets the object and the table of the
  interface's methods for that class.  As upstream has it: the runtime is
  asked, then asked for the table; the object gets a reference, what Dest
  held gives its own back, the table is stored and then the object. }
function TLowerCalls.LowerSupports(AExpr: TSupportsExpr): TMirOperand;
var
  Obj, Info: TMirOperand;
  IV: TLocal;
  Res, Tab, Yes, Old: Int;
  IsOne, Done: string;
begin
  if (AExpr.OutVarName = '') and (AExpr.ResolvedIntfType <> nil) and
     (AExpr.ResolvedIntfType.Kind = tyInterface) and (AExpr.Obj.ResolvedType <> nil) and
     ((AExpr.Obj.ResolvedType.Kind = tyClass) or IsIntf(AExpr.Obj.ResolvedType)) then
  begin
    { the question alone: whether the object answers the interface }
    if IsIntf(AExpr.Obj.ResolvedType) then
      Obj := IntfObject(AExpr.Obj, 'Supports')
    else
    begin
      Obj := LowerExpr(AExpr.Obj);
      if FOwned or (Obj.Typ <> mtPtr) then
        Unsupported('Supports of a call''s result');
    end;
    Info := B.R(B.SymAddr('typeinfo_' + ClassStem(AExpr.ResolvedIntfType)), mtPtr);
    Yes := B.Call('_ImplementsInterface', mtI64, [Obj, Info]);
    FCallOwned := False;
    Exit(B.R(B.Compare(moICmp, mcNe, Low32(B.R(Yes, mtI64)), B.Imm(0, mtI32)), mtI8));
  end;
  if (AExpr.OutVarName = '') or AExpr.OutVarIsGlobal or (AExpr.ResolvedIntfType = nil) or
     (AExpr.ResolvedIntfType.Kind <> tyInterface) or (AExpr.Obj.ResolvedType = nil) or
     (AExpr.Obj.ResolvedType.Kind <> tyClass) then
    Unsupported('Supports of a form not covered');
  IV := IntfVar(nil, AExpr.OutVarName, 'Supports into something');
  Obj := LowerExpr(AExpr.Obj);
  if FOwned or (Obj.Typ <> mtPtr) or (not Obj.IsReg) then
    Unsupported('Supports of a call''s result');
  Info := B.R(B.SymAddr('typeinfo_' + ClassStem(AExpr.ResolvedIntfType)), mtPtr);
  Res := B.Copy(mtI8, B.Imm(0, mtI8));
  IsOne := NewLabel('supports');
  Done := NewLabel('supported');
  Yes := B.Call('_ImplementsInterface', mtI64, [Dup(Obj), Info]);
  Branch(B.R(B.Compare(moICmp, mcNe, Low32(B.R(Yes, mtI64)), B.Imm(0, mtI32)), mtI8),
    IsOne, Done);
  StartBlock(IsOne);
  Tab := B.Call('_GetItab', mtPtr, [Dup(Obj), Dup(Info)]);
  B.Retain(akClass, Dup(Obj));
  B.Store(mtPtr, B.R(Tab, mtPtr),
    B.R(B.Binary(moAdd, mtPtr, B.R(IV.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr));
  Old := B.Load(mtPtr, B.R(IV.Reg, mtPtr));
  B.Store(mtPtr, Dup(Obj), B.R(IV.Reg, mtPtr));
  B.Release(akClass, B.R(Old, mtPtr));
  B.CopyTo(Res, mtI8, B.Imm(1, mtI8));
  Jump(Done);
  StartBlock(Done);
  FCallOwned := False;
  Result := B.R(Res, mtI8);
end;

{ Where a variable of this routine or a field of Self keeps the two words
  of a 'procedure of object' value. }
function TLowerCalls.MethodPtrPlace(AExpr: TASTExpr): TMirOperand;
var
  V: TLocal;
  Id: TIdentExpr;
begin
  if not (AExpr is TIdentExpr) then
    Unsupported('method pointer that is not a variable or a field of Self');
  Id := TIdentExpr(AExpr);
  if Id.IsImplicitSelf and (Id.ImplicitFieldInfo <> nil) and
     IsMethodPtr(TFieldInfo(Id.ImplicitFieldInfo).TypeDesc) then
    Exit(FieldAddr(SelfValue(), TFieldInfo(Id.ImplicitFieldInfo)));
  V := FindVar(Id.Name);
  if Id.IsGlobal or Id.IsImplicitSelf or (V = nil) or (not IsMethodPtr(V.Desc)) or V.ByRef or
     (V.Slot <> '') then
    Unsupported('method pointer that is not a variable or a field of Self');
  Result := B.R(V.Reg, mtPtr);
end;

{ ADest := AExpr for a 'procedure of object' place: nil clears the two
  words; @Obj.Method writes the object, borrowed, and the routine. }
procedure TLowerCalls.AssignMethodPtr(ADest: TMirOperand; AExpr: TASTExpr);
var
  A, S: Int;
begin
  if AExpr is TNilLiteral then
  begin
    A := B.Copy(mtPtr, ADest);
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(A, mtPtr));
    B.Store(mtPtr, B.Imm(0, mtPtr),
      B.R(B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(8, mtPtr)), mtPtr));
    Exit;
  end;
  if (AExpr is TFuncCallExpr) and TFuncCallExpr(AExpr).IsTypeCast and
     (TFuncCallExpr(AExpr).Args.Count = 1) and
     (TASTExpr(TFuncCallExpr(AExpr).Args.Items[0]).ResolvedType <> nil) and
     (TASTExpr(TFuncCallExpr(AExpr).Args.Items[0]).ResolvedType.Kind = tyRecord) and
     IsPlainRecord(TASTExpr(TFuncCallExpr(AExpr).Args.Items[0]).ResolvedType) and
     (TASTExpr(TFuncCallExpr(AExpr).Args.Items[0]).ResolvedType.RawSize() = 16) and
     ((TFuncCallExpr(AExpr).Args.Items[0] is TIdentExpr) or
      (TFuncCallExpr(AExpr).Args.Items[0] is TFieldAccessExpr)) then
  begin
    { a record of two words taken as a method pointer: its two words }
    A := B.Copy(mtPtr, ADest);
    S := B.Copy(mtPtr, LowerExpr(TASTExpr(TFuncCallExpr(AExpr).Args.Items[0])));
    B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(S, mtPtr)), mtPtr), B.R(A, mtPtr));
    B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(S, mtPtr),
      B.Imm(8, mtPtr)), mtPtr)), mtPtr),
      B.R(B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(8, mtPtr)), mtPtr));
    Exit;
  end;
  MethodPtrArgument(AExpr, 'an assignment', ADest);
end;

function TLowerCalls.MethodPtrArgument(AExpr: TASTExpr; const AName: string;
  ADest: TMirOperand = nil): TMirOperand;
var
  FA: TFieldAccessExpr;
  MD: TMethodDecl;
  V: TLocal;
  Recv: TMirOperand;
  Slot: string;
  A, Code, VT: Int;
begin
  if (AExpr is TIdentExpr) and (not TIdentExpr(AExpr).IsGlobal) and
     (not TIdentExpr(AExpr).IsImplicitSelf) then
  begin
    V := FindVar(TIdentExpr(AExpr).Name);
    if (V = nil) or (not IsMethodPtr(V.Desc)) or V.ByRef or (V.Slot <> '') then
      Unsupported('method pointer argument to ' + AName + ' that is not a variable of this routine');
    if ADest <> nil then
    begin
      { a copy of the variable's two words }
      A := B.Copy(mtPtr, ADest);
      B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(V.Reg, mtPtr)), mtPtr), B.R(A, mtPtr));
      B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr),
        B.Imm(8, mtPtr)), mtPtr)), mtPtr),
        B.R(B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(8, mtPtr)), mtPtr));
      Exit(B.R(A, mtPtr));
    end;
    Exit(B.R(V.Reg, mtPtr));
  end;
  if not ((AExpr is TAddrOfExpr) and (TAddrOfExpr(AExpr).Expr is TFieldAccessExpr)) then
    Unsupported('method pointer argument to ' + AName + ' of a kind not covered');
  FA := TFieldAccessExpr(TAddrOfExpr(AExpr).Expr);
  if not (FA.ResolvedMethod is TMethodDecl) then
    Unsupported('method pointer argument to ' + AName + ' of a kind not covered');
  MD := TMethodDecl(FA.ResolvedMethod);
  if MD.IsRecordMethod or MD.IsStatic or MD.IsExternal or (MD.TypeParams <> nil) or
     (MD.OwnerTypeParams <> nil) or (MD.OwnerTypeName = '') then
    Unsupported('address of a method that is static, generic or a record''s');
  if FA.Base <> nil then
  begin
    if (FA.Base.ResolvedType = nil) or (FA.Base.ResolvedType.Kind <> tyClass) then
      Unsupported('address of a method of something that is not an object');
    Recv := LowerExpr(FA.Base);
    if FOwned or (Recv.Typ <> mtPtr) then
      Unsupported('address of a method of a call''s result');
  end
  else if SameText(FA.RecordName, 'Self') and (FSelfReg >= 0) then
    Recv := SelfValue()
  else
  begin
    V := FindVar(FA.RecordName);
    if (V = nil) or FA.IsVarParam or FA.IsGlobal or (V.Desc = nil) or (V.Desc.Kind <> tyClass) or
       V.ByRef then
      Unsupported('address of a method of something that is not a local object');
    Recv := ReadVar(V);
  end;
  if ADest <> nil then
    A := B.Copy(mtPtr, ADest)
  else
  begin
    Inc(FRecTemps);
    Slot := 'mp' + IntToStr(FRecTemps);
    B.AddSlot(Slot, 16, 8);
    A := B.SlotAddr(Slot);
  end;
  B.Store(mtPtr, Dup(Recv), B.R(B.Binary(moAdd, mtPtr, B.R(A, mtPtr), B.Imm(8, mtPtr)), mtPtr));
  if MD.VTableSlot >= 0 then
  begin
    { the method the object's class has in that slot }
    VT := B.Load(mtPtr, Recv);
    Code := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(VT, mtPtr),
      B.Imm((MD.VTableSlot + 1) * 8, mtPtr)), mtPtr));
  end
  else
    Code := B.SymAddr(MirRoutineSymbol(MD));
  B.Store(mtPtr, B.R(Code, mtPtr), B.R(A, mtPtr));
  Result := B.R(A, mtPtr);
end;

{ An argument for a var or out parameter: the address of a variable of this
  routine.  A variable held in a register has none: the routine is lowered
  again with that variable in a frame slot. }
{ Where the fixed array an argument names is: a variable's, a field's, a
  module-level one's, or the block a call wrote. }
function TLowerCalls.FixedArrayArgument(AExpr: TASTExpr; AParam: TMethodParam;
  const AName: string): TMirOperand;
var
  ArrT: TTypeDesc;
  IsCall: Boolean;
begin
  if IsBigSet(AParam.ResolvedType) then
  begin
    { a set of more than 64 members: where its bitmap is }
    if AParam.IsVarParam or AParam.IsOutParam or (not IsBigSet(AExpr.ResolvedType)) or
       (AExpr.ResolvedType.RawSize() <> AParam.ResolvedType.RawSize()) then
      Unsupported('set argument to ' + AName + ' of a kind not covered');
    Result := ArrayStorage(AExpr, ArrT);
    if (not Result.IsReg) or (Result.Typ <> mtPtr) then
      Unsupported('set argument to ' + AName + ' of a kind not covered');
    Exit;
  end;
  if (AExpr.ResolvedType = nil) or not IsPlainStaticArray(AExpr.ResolvedType) or
     (AExpr.ResolvedType.RawSize() <> AParam.ResolvedType.RawSize()) or
     (ElemTypeOf(AExpr.ResolvedType) = nil) or (ElemTypeOf(AParam.ResolvedType) = nil) or
     (ByteSizeOf(ElemTypeOf(AExpr.ResolvedType)) <> ByteSizeOf(ElemTypeOf(AParam.ResolvedType))) then
    Unsupported('fixed-array argument to ' + AName + ' of another type');
  IsCall := ((AExpr is TFuncCallExpr) and (TFuncCallExpr(AExpr).ResolvedDecl <> nil) and
     (not TFuncCallExpr(AExpr).IsTypeCast)) or
    ((AExpr is TMethodCallExpr) and (TMethodCallExpr(AExpr).ResolvedMethod <> nil));
  if IsCall then
  begin
    if AParam.IsVarParam or AParam.IsOutParam then
      Unsupported('fixed-array argument to ' + AName + ' that is not a variable');
    Result := LowerExpr(AExpr);
    if (not Result.IsReg) or (Result.Typ <> mtPtr) then
      Unsupported('fixed-array argument to ' + AName + ' of a kind not covered');
    Exit;
  end;
  Result := ArrayStorage(AExpr, ArrT);
  if (ArrT = nil) or (ArrT.RawSize() <> AParam.ResolvedType.RawSize()) then
    Unsupported('fixed-array argument to ' + AName + ' of another type');
end;

function TLowerCalls.AddressArgument(AExpr: TASTExpr; AParam: TMethodParam;
  const AName: string): TMirOperand;
var
  Id: TIdentExpr;
  V: TLocal;
  Field: TFieldInfo;
  ElT, ArrT: TTypeDesc;
begin
  if IsFieldPlace(AExpr) then
  begin
    Result := FieldPlace(AExpr, 'argument passed by reference to ' + AName, Field);
    if (Field.TypeDesc = nil) or (AParam.ResolvedType = nil) or
       (Field.TypeDesc.Kind <> AParam.ResolvedType.Kind) then
      Unsupported('argument passed by reference to ' + AName + ' as another type');
    if Field.TypeDesc.Kind = tyRecord then
    begin
      { a record goes by its address whatever the mode }
      if Field.TypeDesc <> AParam.ResolvedType then
        Unsupported('argument passed by reference to ' + AName + ' as another type');
    end
    else if (KindOf(Field.TypeDesc) = vkNone) or
            (ByteSizeOf(Field.TypeDesc) <> ByteSizeOf(AParam.ResolvedType)) then
      Unsupported('argument passed by reference to ' + AName + ' as another type');
    Exit;
  end;
  if IsGlobalPlace(AExpr) then
  begin
    { a record goes by its address whatever the mode }
    if (AParam.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyRecord) and
       (AExpr.ResolvedType = AParam.ResolvedType) then
      Exit(GlobalAddr(TIdentExpr(AExpr).Name));
    if (AParam.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> AParam.ResolvedType.Kind) or
       (KindOf(AExpr.ResolvedType) = vkNone) or
       (ByteSizeOf(AExpr.ResolvedType) <> ByteSizeOf(AParam.ResolvedType)) then
      Unsupported('argument passed by reference to ' + AName + ' as another type');
    Exit(GlobalAddr(TIdentExpr(AExpr).Name));
  end;
  if (AExpr is TStringSubscriptExpr) and (TStringSubscriptExpr(AExpr).IndexExpr <> nil) and
     (TStringSubscriptExpr(AExpr).StrExpr.ResolvedType <> nil) and
     ((TStringSubscriptExpr(AExpr).StrExpr.ResolvedType.Kind = tyDynArray) or
      IsPlainStaticArray(TStringSubscriptExpr(AExpr).StrExpr.ResolvedType) or
      (CountedArrayFields(TStringSubscriptExpr(AExpr).StrExpr.ResolvedType) <> '')) then
  begin
    { an element of an array: its address, the index checked as for a
      read; a counted one too, which the routine called keeps the count of }
    ElT := ElemTypeOf(TStringSubscriptExpr(AExpr).StrExpr.ResolvedType);
    if (ElT <> nil) and (ElT.Kind = tyRecord) then
    begin
      { a record of the array: where it is }
      if ElT <> AParam.ResolvedType then
        Unsupported('argument passed by reference to ' + AName + ' as another type');
    end
    else if (ElT <> nil) and IsManaged(ElT) and (ElT = AParam.ResolvedType) then
    begin
    end
    else if (ElT = nil) or (AParam.ResolvedType = nil) or IsManaged(ElT) or
       (KindOf(ElT) = vkNone) or (ElT.Kind <> AParam.ResolvedType.Kind) or
       (ByteSizeOf(ElT) <> ByteSizeOf(AParam.ResolvedType)) then
      Unsupported('argument passed by reference to ' + AName + ' as another type');
    if not QuietIndex(TStringSubscriptExpr(AExpr).IndexExpr) then
      Unsupported('array index that may call');
    Result := ArrayStorage(TStringSubscriptExpr(AExpr).StrExpr, ArrT);
    Exit(ElemAddr(Result, ArrT,
      LowerInt(TStringSubscriptExpr(AExpr).IndexExpr, 'array index')));
  end;
  if not (AExpr is TIdentExpr) then
    Unsupported('argument passed by reference to ' + AName + ' that is not a variable');
  Id := TIdentExpr(AExpr);
  V := FindVar(Id.Name);
  if (V = nil) or Id.IsGlobal or Id.IsImplicitSelf or Id.IsImplicitSelfMethod or
     Id.IsConstant or Id.IsMetaclassRef or (Id.QualifierUnit <> '') then
    Unsupported('argument passed by reference to ' + AName + ' that is not a local');
  if (V.Desc = nil) or (AParam.ResolvedType = nil) or
     (V.Desc.Kind <> AParam.ResolvedType.Kind) or
     (ByteSizeOf(V.Desc) <> ByteSizeOf(AParam.ResolvedType)) or
     ((V.Desc.Kind = tyRecord) and (V.Desc <> AParam.ResolvedType)) then
    Unsupported('argument passed by reference to ' + AName + ' as another type');
  if V.IsConst then
    Unsupported('argument passed by reference to ' + AName + ' from a const parameter');
  if V.ByRef then
    Result := B.R(V.Reg, mtPtr)
  else if V.Slot <> '' then
    Result := B.R(B.SlotAddr(V.Slot), mtPtr)
  else
  begin
    if (FAddrTaken = nil) or (FAddrTaken.IndexOf(LowerCase(Id.Name)) >= 0) then
      Unsupported('argument passed by reference to ' + AName + ' from a const parameter');
    FAddrTaken.Add(LowerCase(Id.Name));
    raise EMirAddressTaken.Create(Id.Name);
  end;
end;

{ What a nested routine is handed for a variable of this routine it uses:
  the variable's address.  A variable held in a register has none: the
  routine is lowered again with it in the frame, as for a var argument.
  Only what is one word and lives in one place is handed over: not a record,
  an array of fixed size or an open array. }
function TLowerCalls.CaptureAddress(const AName, ACallee: string): TMirOperand;
var
  V: TLocal;
  I: Int;
  IsRefParam: Boolean;
begin
  if (FDecl.EnclosingDecl <> nil) and (not FDecl.IsAnonThunk) then
  begin
    { a nested routine calling itself or one beside it: the places it was
      handed, passed on.  Upstream passes the address of its own copy of a
      var parameter's address instead of the place it received; both hold
      the same address. }
    if SameText(AName, 'Self') then
    begin
      if FSelfPlace < 0 then
        Unsupported('Self captured by ' + ACallee);
      Exit(B.R(FSelfPlace, mtPtr));
    end;
    V := FindVar(AName);
    if V = nil then
      Unsupported('variable ' + AName + ' captured by ' + ACallee);
    if V.HasPlace then
      Exit(B.R(V.Place, mtPtr));
    { a variable of this routine's own, used by one declared inside it:
      its address, as for a routine that is not nested }
  end
  else if SameText(AName, 'Self') then
  begin
    if FSelfReg < 0 then
      Unsupported('Self captured by ' + ACallee + ' outside a method');
    if FSelfSlot <> '' then
      Exit(B.R(B.SlotAddr(FSelfSlot), mtPtr));
    if (FAddrTaken = nil) or (FAddrTaken.IndexOf('self') >= 0) then
      Unsupported('Self captured by ' + ACallee);
    FAddrTaken.Add('self');
    raise EMirAddressTaken.Create('Self');
  end;
  V := FindVar(AName);
  if (V <> nil) and (IsRefProc(V.Desc) or IsMethodPtr(V.Desc)) and (not V.ByRef) and
     (V.Slot = '') and (not V.InEnv) and (not V.Weak) then
    { a closure the routine was given, or a 'procedure of object': the
      address of the routine's own two words, which is what the variable is }
    Exit(B.R(V.Reg, mtPtr));
  if (V = nil) or (V.Desc = nil) or
     ((KindOf(V.Desc) = vkNone) and (not IsManaged(V.Desc)) and
      (V.Desc.Kind <> tyRecord) and not IsIntf(V.Desc)) or
     V.Weak or
     (((V.Desc.Kind = tyRecord) or IsIntf(V.Desc)) and
      ((not V.ByRef) or (V.Slot <> '') or V.InEnv or SameText(AName, 'Result'))) then
    Unsupported('variable ' + AName + ' captured by ' + ACallee);
  IsRefParam := False;
  for I := 0 to FDecl.Params.Count - 1 do
    if SameText(TMethodParam(FDecl.Params.Items[I]).ParamName, AName) and
       (TMethodParam(FDecl.Params.Items[I]).IsVarParam or
        TMethodParam(FDecl.Params.Items[I]).IsOutParam or
        (V.Desc.Kind = tyRecord)) then
      { a record parameter of any mode is an address the routine holds:
        the nested routine is handed the place that holds it, as for var }
      IsRefParam := True;
  if V.ByRef and IsRefParam then
  begin
    { a var or out parameter: upstream hands the nested routine the place
      in the frame that holds the caller's address, and the nested routine
      follows it twice }
    if V.Slot <> '' then
      Unsupported('variable ' + AName + ' captured by ' + ACallee);
    Inc(FRecTemps);
    B.AddSlot('cp' + IntToStr(FRecTemps), 8, 8);
    Result := B.R(B.SlotAddr('cp' + IntToStr(FRecTemps)), mtPtr);
    B.Store(mtPtr, B.R(V.Reg, mtPtr), Dup(Result));
  end
  else if V.ByRef then
    Result := B.R(V.Reg, mtPtr)
  else if V.Slot <> '' then
    Result := B.R(B.SlotAddr(V.Slot), mtPtr)
  else
  begin
    if (FAddrTaken = nil) or (FAddrTaken.IndexOf(LowerCase(AName)) >= 0) then
      Unsupported('variable ' + AName + ' captured by ' + ACallee);
    FAddrTaken.Add(LowerCase(AName));
    raise EMirAddressTaken.Create(AName);
  end;
end;

{ Returns nil for a procedure.  ASelf is the receiver of a method call.
  AVirtual dispatches through the receiver's vtable, whose slot k is at
  offset (k + 1) * 8. }
function TLowerCalls.LowerCall(ADecl: TMethodDecl; AArgs: TObjectList; const AName: string;
  ASelf: TMirOperand; AVirtual: Boolean; const AGlobalSelf: string = ''): TMirOperand;
var
  Ops, Parts, AO: TObjectList;
  I, Reg, Mark, RMark, VT, Fn, SelfAt, Pass: Int;
  Op: TMirOperand;
  Want, Ret, RLo, RHi: TMirType;
  RecRet, RecSret, IntfRet, PinPlain: Boolean;
  CDest: Int;
  OAData, OAHigh: TMirOperand;
  Dest, IDest, WObj, WTab: Int;
  WHeld: Boolean;
  Slot, Sym: string;
  IV: TLocal;
  CtorType: TTypeDesc;
  CtorMeta: TMirOperand;
  CtorLine: Int;
  CtorSlot: string;
begin
  Result := nil;
  { taken before anything else is lowered: an argument's own call must not
    find it }
  Dest := FRecDestReg;
  FRecDestReg := -1;
  CtorType := FCtorType;
  CtorMeta := FCtorMeta;
  CtorLine := FCtorLine;
  CtorSlot := FCtorSlot;
  FCtorType := nil;
  FCtorMeta := nil;
  IDest := FIntfDestReg;
  FIntfDestReg := -1;
  if ADecl = nil then
    Unsupported('call to built-in or unresolved routine ' + AName);
  CheckSignature(ADecl, True);
  if ((ADecl.OwnerTypeName <> '') and (not ADecl.IsStatic)) <>
     ((ASelf <> nil) or (AGlobalSelf <> '') or (CtorType <> nil)) then
    Unsupported('call to ' + AName + ' with or without a receiver, against its declaration');
  if (AArgs.Count <> ADecl.Params.Count) and
     not (ADecl.IsVarArgs and (AArgs.Count > ADecl.Params.Count)) then
    Unsupported('call to ' + AName + ' relying on default arguments');
  RecRet := (ADecl.ResolvedReturnType <> nil) and (ADecl.ResolvedReturnType.Kind = tyRecord);
  RecSret := False;
  if IsPlainStaticArray(ADecl.ResolvedReturnType) then
  begin
    { a fixed array comes back as a record does: in a place of the
      caller's, cleared before the arguments are evaluated }
    RecRet := True;
    RecSret := True;
    if Dest < 0 then
    begin
      Inc(FRecTemps);
      Slot := 'rt' + IntToStr(FRecTemps);
      B.AddSlot(Slot, ((ADecl.ResolvedReturnType.RawSize() + 7) div 8) * 8, 8);
      Dest := B.SlotAddr(Slot);
    end;
    B.Call('memset', mtVoid, [B.R(Dest, mtPtr), B.Imm(0, mtI64),
      B.Imm(ADecl.ResolvedReturnType.RawSize(), mtI64)]);
  end
  else if RecRet then
  begin
    { A record comes back in a place of the caller's: the variable being
      assigned, or a block of the frame.  One that comes through a buffer
      finds it cleared, and cleared before the arguments are evaluated, as
      upstream has it. }
    RecSret := RecordResultBySret(ADecl.ResolvedReturnType);
    if (Dest < 0) and not IsPlainRecord(ADecl.ResolvedReturnType) then
      Dest := NewRecordTemp(ADecl.ResolvedReturnType);
    if Dest < 0 then
    begin
      Inc(FRecTemps);
      Slot := 'rt' + IntToStr(FRecTemps);
      B.AddSlot(Slot, ((ADecl.ResolvedReturnType.RawSize() + 7) div 8) * 8, 8);
      Dest := B.SlotAddr(Slot);
    end;
    { what the place held goes first }
    if not IsPlainRecord(ADecl.ResolvedReturnType) then
      ReleaseFields(RecordFields(ADecl.ResolvedReturnType), Dest);
    if RecSret then
      B.Call('memset', mtVoid, [B.R(Dest, mtPtr), B.Imm(0, mtI64),
        B.Imm(ADecl.ResolvedReturnType.RawSize(), mtI64)]);
  end
  else if Dest >= 0 then
    Unsupported('record assigned from a call that does not return one');
  { a record an argument's call returns is given up when this call
    returns, as upstream has it; the place of this call's own result is
    not among them }
  RMark := FRecLive.Count;
  IntfRet := IsIntf(ADecl.ResolvedReturnType);
  if IntfRet <> (IDest >= 0) then
    Unsupported('interface result of ' + AName + ' that is not assigned to a variable');
  if IntfRet then
  begin
    { the two words the callee writes, cleared before the arguments are
      evaluated, as upstream has it }
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(IDest, mtPtr));
    B.Store(mtPtr, B.Imm(0, mtPtr),
      B.R(B.Binary(moAdd, mtPtr, B.R(IDest, mtPtr), B.Imm(8, mtPtr)), mtPtr));
  end;
  { a routine that takes a string by reference can reach a variable lent to
    another of its parameters (upstream's ParamsHaveVarString) }
  PinPlain := False;
  for I := 0 to ADecl.Params.Count - 1 do
    if TMethodParam(ADecl.Params.Items[I]).IsVarParam and
       (TMethodParam(ADecl.Params.Items[I]).ResolvedType <> nil) and
       TMethodParam(ADecl.Params.Items[I]).ResolvedType.IsString() then
      PinPlain := True;
  Ops := TObjectList.Create(False);
  Parts := nil;
  Mark := FHeld.Count;
  try
    if (ADecl.EnclosingDecl <> nil) and (ADecl.CapturedVars <> nil) then
      for I := 0 to ADecl.CapturedVars.Count - 1 do
        Ops.Add(CaptureAddress(ADecl.CapturedVars.Strings[I], AName));
    if RecSret then
      Ops.Add(B.R(Dest, mtPtr));
    if IntfRet then
      Ops.Add(B.R(IDest, mtPtr));
    SelfAt := Ops.Count;
    if ASelf <> nil then
      Ops.Add(ASelf);
    { Upstream evaluates first, in their order, the arguments it has to keep
      until the call returns or build aside (EmitArgHoist): a list written
      for an open array, a record or an interface a call returns, an object
      or an array a call hands over, a string that is not a literal or a
      plain variable of the routine.  The others follow, in their order. }
    Parts := TObjectList.Create(True);
    for I := 0 to AArgs.Count - 1 do
      Parts.Add(TObjectList.Create(False));
    for Pass := 0 to 1 do
    for I := 0 to AArgs.Count - 1 do
    begin
      AO := TObjectList(Parts.Items[I]);
      if ((I < ADecl.Params.Count) and
          ArgHoisted(TASTExpr(AArgs.Items[I]),
            TMethodParam(ADecl.Params.Items[I]).IsVarParam or
            TMethodParam(ADecl.Params.Items[I]).IsOutParam,
            TMethodParam(ADecl.Params.Items[I]).IsOpenArray,
            (TMethodParam(ADecl.Params.Items[I]).ResolvedType <> nil) and
            (TMethodParam(ADecl.Params.Items[I]).ResolvedType.Kind = tyString),
            PinPlain)) <> (Pass = 0) then
        Continue;
      if I >= ADecl.Params.Count then
      begin
        { past the declared ones, to a routine of C's taking any number: an
          integer or an address, at its full width.  A float would need
          the count of them in a register upstream does not set. }
        if not (KindOf(TASTExpr(AArgs.Items[I]).ResolvedType) in [vkInt, vkPtr]) then
          Unsupported('argument of a kind not covered past the declared ones of ' + AName);
        Op := LowerExpr(TASTExpr(AArgs.Items[I]));
        if FOwned or not (Op.Typ in [mtI64, mtPtr]) then
          Unsupported('argument of a kind not covered past the declared ones of ' + AName);
        AO.Add(Op);
        Continue;
      end;
      if IsPlainStaticArray(TMethodParam(ADecl.Params.Items[I]).ResolvedType) then
      begin
        { a fixed array goes by its address whatever the mode }
        AO.Add(FixedArrayArgument(TASTExpr(AArgs.Items[I]),
          TMethodParam(ADecl.Params.Items[I]), AName));
        Continue;
      end;
      if (TMethodParam(ADecl.Params.Items[I]).IsVarParam or
          TMethodParam(ADecl.Params.Items[I]).IsOutParam) and
         not TMethodParam(ADecl.Params.Items[I]).IsOpenArray then
      begin
        AO.Add(AddressArgument(TASTExpr(AArgs.Items[I]),
          TMethodParam(ADecl.Params.Items[I]), AName));
        Continue;
      end;
      if IsRefProc(TMethodParam(ADecl.Params.Items[I]).ResolvedType) then
      begin
        AO.Add(ClosureArgument(TASTExpr(AArgs.Items[I]), AName));
        Continue;
      end;
      if TMethodParam(ADecl.Params.Items[I]).IsOpenArray then
      begin
        OpenArrayArgument(TASTExpr(AArgs.Items[I]), TMethodParam(ADecl.Params.Items[I]), AName,
          OAData, OAHigh);
        AO.Add(OAData);
        AO.Add(OAHigh);
        Continue;
      end;
      if IsMethodPtr(TMethodParam(ADecl.Params.Items[I]).ResolvedType) then
      begin
        AO.Add(MethodPtrArgument(TASTExpr(AArgs.Items[I]), AName));
        Continue;
      end;
      if IsIntf(TMethodParam(ADecl.Params.Items[I]).ResolvedType) then
      begin
        { the two words of a variable of this routine, lent for the call:
          the callee takes its own reference }
        IntfArgument(TASTExpr(AArgs.Items[I]), TMethodParam(ADecl.Params.Items[I]).ResolvedType,
          AName, AO);
        Continue;
      end;
      Op := LowerValueOf(TASTExpr(AArgs.Items[I]), TMethodParam(ADecl.Params.Items[I]).ResolvedType);
      Want := ValueType(TMethodParam(ADecl.Params.Items[I]).ResolvedType, 'argument');
      if Op.Typ <> Want then
        Unsupported('argument conversion in a call to ' + AName);
      if FOwned then
        HoldTemp(Op, TASTExpr(AArgs.Items[I]).ResolvedType)
      else if (TMethodParam(ADecl.Params.Items[I]).ResolvedType.Kind = tyString) and
              (TASTExpr(AArgs.Items[I]).ResolvedType <> nil) and
              (TASTExpr(AArgs.Items[I]).ResolvedType.Kind = tyString) and
              PinsStringArg(TASTExpr(AArgs.Items[I]), PinPlain) then
      begin
        { a string something else can change: a reference for the call }
        B.Retain(akString, Dup(Op));
        HoldTemp(Op, TASTExpr(AArgs.Items[I]).ResolvedType);
      end;
      AO.Add(Op);
    end;
    for I := 0 to Parts.Count - 1 do
      for Pass := 0 to TObjectList(Parts.Items[I]).Count - 1 do
        Ops.Add(TObjectList(Parts.Items[I]).Items[Pass]);
    if CtorType <> nil then
    begin
      { a constructor's instance is made only now, its arguments evaluated:
        one that raises leaves no instance whose constructor never ran
        (upstream's EmitCtorAllocDeferred).  The frame's slot for it was
        opened empty before them. }
      FCtorObj := CtorAllocate(CtorType, CtorMeta, CtorLine);
      ASelf := B.R(FCtorObj, mtPtr);
      B.Store(mtPtr, Dup(ASelf), B.R(B.SlotAddr(CtorSlot), mtPtr));
      Ops.Insert(SelfAt, ASelf);
    end;
    if AGlobalSelf <> '' then
    begin
      { the object a module-level variable holds, read once the arguments
        are ready and kept until the call returns }
      ASelf := B.R(B.Load(mtPtr, GlobalAddr(AGlobalSelf)), mtPtr);
      B.Retain(akClass, Dup(ASelf));
      HoldKind(Dup(ASelf), akClass);
      Ops.Insert(SelfAt, ASelf);
    end;
    Ret := mtVoid;
    if RecRet and not RecSret then
    begin
      RecordResultWords(ADecl.ResolvedReturnType, RLo, RHi);
      Ret := RecordResultType(RLo);
    end
    else if IsRefProc(ADecl.ResolvedReturnType) then
      Ret := mtI64
    else if (ADecl.ResolvedReturnType <> nil) and (not RecRet) and not IntfRet then
      Ret := OwnedType(ADecl.ResolvedReturnType, 'result');
    if AVirtual then
    begin
      VT := B.Load(mtPtr, Dup(ASelf));
      Fn := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(VT, mtPtr),
        B.Imm((ADecl.VTableSlot + 1) * 8, mtPtr)), mtPtr));
      Reg := B.CallIndList(B.R(Fn, mtPtr), Ret, Ops);
    end
    else
      Reg := B.CallList(MirRoutineSymbol(ADecl), Ret, Ops);
    if RecRet and not RecSret then
      StoreRecordResult(ADecl.ResolvedReturnType, Dest, Reg);
    CDest := -1;
    if IsRefProc(ADecl.ResolvedReturnType) then
    begin
      { a closure: its two words go to a place of the frame, this call's own }
      VT := B.CallHi();
      Inc(FRecTemps);
      B.AddSlot('ct' + IntToStr(FRecTemps), 16, 8);
      CDest := B.SlotAddr('ct' + IntToStr(FRecTemps));
      B.Store(mtI64, B.R(Reg, mtI64), B.R(CDest, mtPtr));
      B.Store(mtI64, B.R(VT, mtI64),
        B.R(B.Binary(moAdd, mtPtr, B.R(CDest, mtPtr), B.Imm(8, mtPtr)), mtPtr));
    end;
    FlushRecordTemps(RMark);
    DropTemps(Mark);
    if CDest >= 0 then
    begin
      Result := B.R(CDest, mtPtr);
      FClosCall := True;
    end
    else if IntfRet then
      { the address of the two words, for the assignment that asked }
      Result := B.R(IDest, mtPtr)
    else if RecRet then
      { a record's value is its address }
      Result := B.R(Dest, mtPtr)
    else if Ret <> mtVoid then
      Result := Narrow(B.R(Reg, Ret), ADecl.ResolvedReturnType);
    FCallOwned := IsManaged(ADecl.ResolvedReturnType);
  finally
    Parts.Free();
    Ops.Free();
  end;
end;

{ The stem of the symbols upstream gives a class (typeinfo_, vtable_,
  _FieldCleanup_): the class's name, behind its unit's when the unit
  declares it.  Found by asking which one upstream emitted. }
function TLowerCalls.ClassStem(AType: TTypeDesc): string;
var
  I: Int;
begin
  if (AType = nil) or not (AType.Kind in [tyClass, tyInterface]) or (AType.Name = '') or
     (FEnv = nil) then
    Unsupported('symbols of something that is not a class');
  Result := '';
  { an instance of a generic class has no unit in its name; a unit's dots
    become underscores }
  if (AType.OwningUnit <> '') and (Pos('<', AType.Name) < 0) then
  begin
    for I := 0 to Length(AType.OwningUnit) - 1 do
      if Copy(AType.OwningUnit, I, 1) = '.' then
        Result := Result + '_'
      else
        Result := Result + Copy(AType.OwningUnit, I, 1);
    Result := Result + '_' + CodegenMangle(AType.Name);
  end;
  if (Result = '') or (not FEnv.HasSymbol('typeinfo_' + Result)) then
    Result := CodegenMangle(AType.Name);
  if not FEnv.HasSymbol('typeinfo_' + Result) then
    Unsupported('type information of ' + AType.Name + ', which upstream did not emit');
end;

function TLowerCalls.TypeInfoOf(AType: TTypeDesc): TMirOperand;
begin
  Result := B.R(B.SymAddr('typeinfo_' + ClassStem(AType)), mtPtr);
end;

{ A new instance: zeroed, with its vtable and one reference taken before
  the constructor's body runs.  AMeta: the class is known only when
  running, and the runtime makes the instance from its type information.
  Under leak tracking the instance is registered before the constructor
  runs, as upstream has it: the object, the name of the class written in
  the source out of its type information, the unit and the line (ALine; 0
  where upstream registers nothing). }
function TLowerCalls.CtorAllocate(AType: TTypeDesc; AMeta: TMirOperand; ALine: Int): Int;
var
  RT: TRecordTypeDesc;
  Stem, Lbl: string;
begin
  RT := TRecordTypeDesc(AType);
  if AMeta <> nil then
    Result := B.Call('_ClassCreate', mtPtr, [Dup(AMeta)])
  else
  begin
    Stem := ClassStem(AType);
    Result := B.Call('_ClassAlloc', mtPtr,
      [B.Imm(RT.TotalSize(), mtI64), B.R(B.SymAddr('_FieldCleanup_' + Stem), mtPtr)]);
    if RT.HasVTable() then
      B.Store(mtPtr, B.R(B.SymAddr('vtable_' + Stem), mtPtr), B.R(Result, mtPtr));
    B.Retain(ArcKindOf(AType), B.R(Result, mtPtr));
  end;
  if (FEnv <> nil) and FEnv.TrackLeaks and ((AMeta = nil) or (ALine > 0)) then
  begin
    Stem := ClassStem(AType);
    Lbl := FEnv.StringLabel(FEnv.LeakUnit);
    if Lbl = '' then
      Unsupported('leak tracking in a unit whose name upstream did not pool');
    B.Call('_LeakTrackerRegister', mtVoid, [B.R(Result, mtPtr),
      B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(B.SymAddr('typeinfo_' + Stem), mtPtr),
        B.Imm(16, mtPtr)), mtPtr)), mtPtr),
      B.R(B.Binary(moAdd, mtPtr, B.R(B.SymAddr(Lbl), mtPtr), B.Imm(24, mtPtr)), mtPtr),
      B.Imm(ALine, mtI64)]);
  end;
end;

{ TypeName.Create(Args): the arguments, then a new instance, then the
  constructor's body.  While the body runs the instance is the frame's, so
  a constructor that raises has it released; an argument that raises finds
  no instance yet (upstream 2a834a18).  Afterwards the reference is the
  result's. }
function TLowerCalls.LowerConstruct(AType: TTypeDesc; ADecl: TMethodDecl; AArgs: TObjectList;
  const AName: string; AMeta: TMirOperand = nil; ALine: Int = 0): TMirOperand;
var
  RT: TRecordTypeDesc;
  Stem, Impl: string;
  Obj, Mark, Slot, VT, Fn: Int;
  Ops: TObjectList;
begin
  if not (AType is TRecordTypeDesc) then
    Unsupported('constructor call on something that is not a class');
  RT := TRecordTypeDesc(AType);
  Impl := '';
  if AMeta = nil then
  begin
    Stem := ClassStem(AType);
    if (not FEnv.HasSymbol('_FieldCleanup_' + Stem)) or
       (RT.HasVTable() and not FEnv.HasSymbol('vtable_' + Stem)) then
      Unsupported('constructor call of ' + AType.Name + ', whose symbols upstream did not emit');
    { what the class has for AfterConstruction is called by name once the
      constructor is back; TObject's does nothing and is not called }
    Slot := RT.FindVTableSlot('AfterConstruction');
    if Slot >= 0 then
    begin
      Impl := RT.VTableEntryAt(Slot).ImplName;
      if Copy(Impl, 0, 1) = '$' then
        Impl := Copy(Impl, 1, Length(Impl));
      if SameText(Impl, 'TObject_AfterConstruction') then
        Impl := '';
      if Impl <> '' then
      begin
        Impl := CodegenMangle(Impl);
        if not FEnv.HasSymbol(Impl) then
          Unsupported('constructor call of a class whose AfterConstruction upstream names otherwise');
      end;
    end;
  end;
  if (ADecl <> nil) and (ADecl.ResolvedEmitName = '') then
    Unsupported('constructor ' + AName + ' with no resolved symbol');
  Obj := -1;
  if ADecl = nil then
    { no constructor of its own, so no arguments: made at once }
    Obj := CtorAllocate(AType, AMeta, ALine);
  if (ADecl <> nil) or (Impl <> '') or (AMeta <> nil) then
  begin
    Mark := FHeld.Count;
    if ADecl <> nil then
    begin
      HoldTemp(B.Imm(0, mtPtr), AType);
      FCtorType := AType;
      FCtorMeta := AMeta;
      FCtorLine := ALine;
      FCtorSlot := FHeld.Strings[Mark];
      FCtorObj := -1;
      LowerCall(ADecl, AArgs, AName, nil, (AMeta <> nil) and (ADecl.VTableSlot >= 0));
      Obj := FCtorObj;
      if Obj < 0 then
        Unsupported('constructor ' + AName + ' whose instance was not made');
    end
    else
      HoldTemp(B.R(Obj, mtPtr), AType);
    if AMeta <> nil then
    begin
      { through the instance's table of methods }
      VT := B.Load(mtPtr, B.R(Obj, mtPtr));
      Fn := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(VT, mtPtr),
        B.Imm((AFTER_CONSTRUCTION_SLOT + 1) * 8, mtPtr)), mtPtr));
      Ops := TObjectList.Create(False);
      try
        Ops.Add(B.R(Obj, mtPtr));
        B.CallIndList(B.R(Fn, mtPtr), mtVoid, Ops);
      finally
        Ops.Free();
      end;
    end
    else if Impl <> '' then
      B.Call(Impl, mtVoid, [B.R(Obj, mtPtr)]);
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(B.SlotAddr(FHeld.Strings[Mark]), mtPtr));
    FHeld.Delete(Mark);
  end;
  Result := B.R(Obj, mtPtr);
  FCallOwned := True;
end;

function TLowerCalls.LowerFuncCall(ACall: TFuncCallExpr): TMirOperand;
var
  Fresh: Boolean;
  RA, RB, RC: TMirOperand;
  RMark: Int;
  CSrc: TASTExpr;
  CArr, CElem: TTypeDesc;
  CHook: string;
begin
  FCallFresh := False;
  Result := nil;
  FCallOwned := False;
  if IsArrayConstCopy(ACall) then
  begin
    { an array constant given to a dynamic array (upstream e1413426): a new
      array holding a copy of the constant's elements, owned as a
      function's result is }
    CSrc := TASTExpr(ACall.Args.Items[0]);
    if (CSrc.ResolvedType = nil) or (CSrc.ResolvedType.Kind <> tyStaticArray) or
       (ACall.ResolvedType = nil) or (ACall.ResolvedType.Kind <> tyDynArray) then
      Unsupported('copy of an array constant of a kind not covered');
    CElem := ElemTypeOf(ACall.ResolvedType);
    if CElem = nil then
      Unsupported('copy of an array constant of a kind not covered');
    CHook := DynElemHook(CElem);
    if CHook = '?' then
      Unsupported('copy of an array constant of ' + CElem.Name);
    RA := ArrayStorage(CSrc, CArr);
    if CHook = '' then
      RB := B.Imm(0, mtPtr)
    else
      RB := B.R(B.SymAddr(CHook), mtPtr);
    Result := B.R(B.Call('_DynArrayFromElems', mtPtr, [RA,
      B.Imm(TStaticArrayTypeDesc(CSrc.ResolvedType).HighBound + 1, mtI64),
      B.Imm(CElem.RawSize(), mtI64), RB]), mtPtr);
    FCallOwned := True;
    Exit;
  end;
  if ACall.IsProcFieldCall and (ACall.LoweredCall = nil) and (ACall.ProcFieldInfo <> nil) and
     (ACall.ProcFieldInfo.TypeDesc <> nil) and
     (ACall.ProcFieldInfo.TypeDesc.Kind = tyProcedural) and (FSelfReg >= 0) then
  begin
    { a field of Self that holds a 'function of object' }
    Result := LowerIndirectCall(ACall.ProcFieldInfo.TypeDesc, ACall.Name, False, ACall.Args,
      ACall.ProcFieldInfo);
    FCallFresh := False;
    if Result = nil then
      Unsupported('procedure ' + ACall.Name + ' used as a value');
    Exit;
  end;
  if (ACall.IsBuiltinHasClassAttr and (ACall.Args.Count = 2)) or
     ((ACall.AttrRTTIBuiltin <> '') and (ACall.Args.Count in [2, 3])) then
  begin
    { what the attributes of a class or of a published method say, asked
      of the runtime: the class as a value, then an attribute's class or a
      method's name, then an index.  An attribute comes back borrowed. }
    RMark := FHeld.Count;
    RA := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (RA.Typ <> mtPtr) then
      Unsupported('indirect call ' + ACall.Name);
    if (TASTExpr(ACall.Args.Items[1]).ResolvedType <> nil) and
       (TASTExpr(ACall.Args.Items[1]).ResolvedType.Kind = tyString) then
      RB := StringOperand(TASTExpr(ACall.Args.Items[1]))
    else
    begin
      RB := LowerExpr(TASTExpr(ACall.Args.Items[1]));
      if FOwned or (RB.Typ <> mtPtr) then
        Unsupported('indirect call ' + ACall.Name);
    end;
    if ACall.Args.Count = 3 then
    begin
      if KindOf(TASTExpr(ACall.Args.Items[2]).ResolvedType) = vkInt then
        RC := LowerInt(TASTExpr(ACall.Args.Items[2]), ACall.Name)
      else
      begin
        { an attribute's class }
        RC := LowerExpr(TASTExpr(ACall.Args.Items[2]));
        if FOwned or (RC.Typ <> mtPtr) then
          Unsupported('indirect call ' + ACall.Name);
      end;
    end;
    if ACall.IsBuiltinHasClassAttr then
      Result := B.R(B.Call('_HasClassAttribute', mtI8, [RA, RB]), mtI8)
    else if SameText(ACall.AttrRTTIBuiltin, 'HasMethodAttribute') then
    begin
      if ACall.Args.Count = 3 then
        Result := B.R(B.Call('_HasMethodAttribute', mtI8, [RA, RB, RC]), mtI8)
      else
        Result := B.R(B.Call('_HasMethodAttribute', mtI8, [RA, RB]), mtI8);
    end
    else if SameText(ACall.AttrRTTIBuiltin, 'MethodAttributeCount') then
    begin
      if (ACall.Args.Count <> 2) or (KindOf(ACall.ResolvedType) <> vkInt) or
         (ByteSizeOf(ACall.ResolvedType) <> 4) then
        Unsupported('indirect call ' + ACall.Name);
      Result := Narrow(B.R(B.Call('_MethodAttributeCount', mtI64, [RA, RB]), mtI64),
        ACall.ResolvedType);
    end
    else
    begin
      if (ACall.ResolvedType = nil) or (ACall.ResolvedType.Kind <> tyClass) then
        Unsupported('indirect call ' + ACall.Name);
      if ACall.Args.Count = 3 then
        Result := B.R(B.Call('_' + ACall.AttrRTTIBuiltin, mtPtr, [RA, RB, RC]), mtPtr)
      else
        Result := B.R(B.Call('_' + ACall.AttrRTTIBuiltin, mtPtr, [RA, RB]), mtPtr);
    end;
    DropTemps(RMark);
    FCallOwned := False;
    FCallFresh := False;
    Exit;
  end;
  if (ACall.LoweredCall <> nil) or
     ACall.IsProcFieldCall or ACall.IsIntfConversion or ACall.IsBuiltinHasClassAttr or
     (ACall.AttrRTTIBuiltin <> '') then
    Unsupported('indirect call ' + ACall.Name);
  if ACall.IsIndirectCall then
  begin
    Result := LowerIndirectCall(ACall.ResolvedProcType, ACall.Name, ACall.IndirectCallIsGlobal,
      ACall.Args);
    FCallFresh := False;
    if Result = nil then
      Unsupported('procedure ' + ACall.Name + ' used as a value');
    Exit;
  end;
  if ACall.ResolvedDecl <> nil then
  begin
    RMark := FRecLive.Count;
    if ACall.IsImplicitSelfMethod then
      Result := LowerCall(TMethodDecl(ACall.ResolvedDecl), ACall.Args, ACall.Name,
        SelfValue(), TMethodDecl(ACall.ResolvedDecl).VTableSlot >= 0)
    else
      Result := LowerCall(TMethodDecl(ACall.ResolvedDecl), ACall.Args, ACall.Name);
    while RMark < FRecLive.Count do
    begin
      FRecLate := FRecLate + ';' + FRecLive.Strings[RMark] + ';';
      Inc(RMark);
    end;
    { an argument may have been a string the runtime made: the result is not }
    FCallFresh := False;
    if Result = nil then
      Unsupported('procedure ' + ACall.Name + ' used as a value');
    Exit;
  end;
  if (IsBuiltinCall(ACall, 'GetCurrentDir') or IsBuiltinCall(ACall, 'GetTempDir')) and
     (ACall.Args.Count = 0) then
  begin
    { a string the runtime makes }
    if IsBuiltinCall(ACall, 'GetTempDir') then
      Result := FreshString(B.CallList('_GetTempDir', mtPtr, FNoArgs))
    else
      Result := FreshString(B.CallList('_GetCurrentDir', mtPtr, FNoArgs));
    FCallOwned := True;
    FCallFresh := True;
    Exit;
  end;
  if IsBuiltinCall(ACall, 'ParamCount') and (ACall.Args.Count = 0) then
  begin
    { the runtime answers a 32-bit integer }
    Result := B.R(B.CallList('_ParamCount', mtI64, FNoArgs), mtI64);
    Result := B.R(B.Convert(moSExt, mtI64, Low32(Result)), mtI64);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'GetProcessID') and (ACall.Args.Count = 0) then
  begin
    { the runtime answers a 32-bit integer }
    Result := B.R(B.CallList('_GetProcessID', mtI64, FNoArgs), mtI64);
    Result := B.R(B.Convert(moSExt, mtI64, Low32(Result)), mtI64);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'ProcessCreate') and (ACall.Args.Count = 0) then
  begin
    { a handle of the runtime's, not a counted value }
    Result := B.R(B.CallList('_ProcessCreate', mtPtr, FNoArgs), mtPtr);
    Exit;
  end;
  if ACall.ResolvesToUserRoutine or (ACall.Args.Count < 1) then
    Unsupported('call to built-in or unresolved routine ' + ACall.Name);
  FCastOwned := False;
  Result := LowerBuiltin(ACall, Fresh);
  { what a cast or a built-in yields is not a reference a call handed over,
    whatever its argument was: it is owned only when the runtime made it }
  FCallOwned := Fresh or FCastOwned;
  FCallFresh := Fresh;
  FCastOwned := False;
end;

{ The built-in procedures that are one call into the runtime.  False for
  any other. }
function TLowerCalls.LowerBuiltinProc(ACall: TProcCall): Boolean;
var
  Arg, Arg2: TMirOperand;
  ArgType: TTypeDesc;
  Mark: Int;
  Rtl: string;
  SetVar: TLocal;
  SetField: TFieldInfo;
begin
  Result := False;
  if ACall.Args.Count < 1 then
    Exit;
  ArgType := TASTExpr(ACall.Args.Items[0]).ResolvedType;
  Mark := FHeld.Count;
  if IsBuiltinCall(ACall, 'FreeMem') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind in [tyPointer, tyPChar]) then
  begin
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (Arg.Typ <> mtPtr) then
      Unsupported('FreeMem of something that is not a plain pointer');
    B.Call('_BlaiseFreeMem', mtVoid, [Arg]);
    Exit(True);
  end;
  if IsBuiltinCall(ACall, 'ZeroMem') and (ACall.Args.Count = 2) and
     (ArgType <> nil) and (ArgType.Kind in [tyPointer, tyPChar]) then
  begin
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (Arg.Typ <> mtPtr) then
      Unsupported('ZeroMem of something that is not a plain pointer');
    Arg2 := LowerInt(TASTExpr(ACall.Args.Items[1]), 'ZeroMem');
    B.Call('memset', mtVoid, [Arg, B.Imm(0, mtI64), Arg2]);
    Exit(True);
  end;
  if (IsBuiltinCall(ACall, 'FillByte') or IsBuiltinCall(ACall, 'Move')) and
     (ACall.ResolvedDecl = nil) and (ACall.Args.Count = 3) then
  begin
    { FillByte(place, count, byte) and Move(from, to, count): the semantic
      pass has already made the places addresses }
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (Arg.Typ <> mtPtr) then
      Unsupported(ACall.Name + ' of something that is not a plain place');
    if IsBuiltinCall(ACall, 'Move') then
    begin
      Arg2 := LowerExpr(TASTExpr(ACall.Args.Items[1]));
      if FOwned or (Arg2.Typ <> mtPtr) then
        Unsupported(ACall.Name + ' of something that is not a plain place');
      B.Call('_BlaiseMove', mtVoid, [Arg, Arg2, LowerInt(TASTExpr(ACall.Args.Items[2]), 'Move')]);
    end
    else
    begin
      Arg2 := LowerInt(TASTExpr(ACall.Args.Items[1]), 'FillByte');
      B.Call('_BlaiseFillByte', mtVoid, [Arg, Arg2,
        LowerInt(TASTExpr(ACall.Args.Items[2]), 'FillByte')]);
    end;
    Exit(True);
  end;
  if (IsBuiltinCall(ACall, 'Include') or IsBuiltinCall(ACall, 'Exclude')) and
     (ACall.ResolvedDecl = nil) and (ACall.Args.Count = 2) and (ArgType <> nil) and
     (ArgType.Kind = tySet) and (KindOf(ArgType) = vkInt) then
  begin
    { the member's bit, at the set's width, then the place, changed there }
    Arg := LowerInt(TASTExpr(ACall.Args.Items[1]), ACall.Name);
    if TSetTypeDesc(ArgType).BitCount > 32 then
      Arg := B.R(B.Binary(moAnd, mtI64, Arg, B.Imm(63, mtI64)), mtI64)
    else
      Arg := B.R(B.Binary(moAnd, mtI64, Arg, B.Imm(31, mtI64)), mtI64);
    Arg := B.R(B.Binary(moShl, mtI64, B.Imm(1, mtI64), Arg), mtI64);
    if IsBuiltinCall(ACall, 'Exclude') then
      Arg := B.R(B.Binary(moXor, mtI64, Arg, B.Imm(-1, mtI64)), mtI64);
    SetVar := nil;
    if IsFieldPlace(TASTExpr(ACall.Args.Items[0])) then
    begin
      Arg2 := FieldPlace(TASTExpr(ACall.Args.Items[0]), ACall.Name, SetField);
      if SetField.TypeDesc <> ArgType then
        Unsupported(ACall.Name + ' on a field of another type');
    end
    else if IsGlobalPlace(TASTExpr(ACall.Args.Items[0])) then
      Arg2 := GlobalAddr(TIdentExpr(ACall.Args.Items[0]).Name)
    else
    begin
      if not (TASTExpr(ACall.Args.Items[0]) is TIdentExpr) then
        Unsupported(ACall.Name + ' on something that is not a variable');
      SetVar := FindVar(TIdentExpr(ACall.Args.Items[0]).Name);
      if (SetVar = nil) or SetVar.IsConst or (SetVar.Desc <> ArgType) then
        Unsupported(ACall.Name + ' on something that is not a variable');
      Arg2 := nil;
      if SetVar.ByRef or (SetVar.Slot <> '') then
        Arg2 := AddrOf(SetVar);
    end;
    if Arg2 = nil then
    begin
      { a variable kept in a register }
      if IsBuiltinCall(ACall, 'Exclude') then
        WriteVar(SetVar, B.R(B.Binary(moAnd, mtI64, ReadVar(SetVar), Arg), mtI64), False, ACall.Name)
      else
        WriteVar(SetVar, B.R(B.Binary(moOr, mtI64, ReadVar(SetVar), Arg), mtI64), False, ACall.Name);
      Exit(True);
    end;
    if Arg2.IsReg then
      Arg2 := B.R(B.Copy(mtPtr, Arg2), mtPtr);
    if IsBuiltinCall(ACall, 'Exclude') then
      StoreAt(Dup(Arg2), ArgType, B.R(B.Binary(moAnd, mtI64,
        LoadAt(Dup(Arg2), ArgType, 'set'), Arg), mtI64), False, False, ACall.Name)
    else
      StoreAt(Dup(Arg2), ArgType, B.R(B.Binary(moOr, mtI64,
        LoadAt(Dup(Arg2), ArgType, 'set'), Arg), mtI64), False, False, ACall.Name);
    Exit(True);
  end;
  if IsBuiltinCall(ACall, 'Sleep') and (ACall.Args.Count = 1) and (KindOf(ArgType) = vkInt) then
  begin
    B.Call('_Sleep', mtVoid, [LowerInt(TASTExpr(ACall.Args.Items[0]), 'Sleep')]);
    Exit(True);
  end;
  Rtl := '';
  if IsBuiltinCall(ACall, 'ProcessExecute') then Rtl := '_ProcessExecute'
  else if IsBuiltinCall(ACall, 'ProcessWaitOnExit') then Rtl := '_ProcessWaitOnExit'
  else if IsBuiltinCall(ACall, 'ProcessFree') then Rtl := '_ProcessFree';
  if (Rtl <> '') and (ACall.Args.Count = 1) and (ArgType <> nil) and (ArgType.Kind = tyPointer) then
  begin
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (Arg.Typ <> mtPtr) then
      Unsupported(ACall.Name + ' of something that is not a plain pointer');
    B.Call(Rtl, mtVoid, [Arg]);
    Exit(True);
  end;
  Rtl := '';
  if IsBuiltinCall(ACall, 'ProcessSetExe') then Rtl := '_ProcessSetExe'
  else if IsBuiltinCall(ACall, 'ProcessAddArg') then Rtl := '_ProcessAddArg';
  if (Rtl <> '') and (ACall.Args.Count = 2) and (ArgType <> nil) and (ArgType.Kind = tyPointer) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType <> nil) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType.Kind = tyString) then
  begin
    { the handle, then the string, which the runtime copies }
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (Arg.Typ <> mtPtr) then
      Unsupported(ACall.Name + ' of something that is not a plain pointer');
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    B.Call(Rtl, mtVoid, [Arg, Arg2]);
    DropTemps(Mark);
    Exit(True);
  end;
  if IsBuiltinCall(ACall, 'Halt') and (ACall.Args.Count = 1) then
  begin
    { the runtime runs the program's teardown and does not come back }
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'Halt');
    B.Call('_HaltProgram', mtVoid, [Arg]);
    Exit(True);
  end;
  if IsBuiltinCall(ACall, 'DeleteFile') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    B.Call('_DeleteFile', mtVoid, [Arg]);
    DropTemps(Mark);
    Exit(True);
  end;
  if IsBuiltinCall(ACall, 'RemoveDir') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    B.Call('_RemoveDir', mtVoid, [Arg]);
    DropTemps(Mark);
    Exit(True);
  end;
  Rtl := '';
  if IsBuiltinCall(ACall, 'WriteFile') then Rtl := '_WriteFile'
  else if IsBuiltinCall(ACall, 'AppendFile') then Rtl := '_AppendFile';
  if (Rtl <> '') and (ACall.Args.Count = 2) and (ArgType <> nil) and
     (ArgType.Kind = tyString) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType <> nil) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType.Kind = tyString) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    B.Call(Rtl, mtVoid, [Arg, Arg2]);
    DropTemps(Mark);
    Exit(True);
  end;
end;

{ The highest or lowest value of an ordinal type, as upstream's backends
  give it.  False for a type that has none of its own: an array, a string. }
function OrdinalBound(AType: TTypeDesc; AHigh: Boolean; out AValue: Int64): Boolean;
begin
  AValue := 0;
  Result := False;
  if AType = nil then
    Exit;
  Result := True;
  if AType.IsSubrange then
  begin
    if AHigh then AValue := AType.SubrangeHigh else AValue := AType.SubrangeLow;
    Exit;
  end;
  case AType.Kind of
    tyEnum:
      if AHigh then AValue := TEnumTypeDesc(AType).MaxOrdinal()
      else AValue := TEnumTypeDesc(AType).MinOrdinal();
    tyBoolean:  if AHigh then AValue := 1;
    tyByte:     if AHigh then AValue := 255;
    tyWord:     if AHigh then AValue := 65535;
    tyUInt32:   if AHigh then AValue := 4294967295;
    tyUInt64:   if AHigh then AValue := -1;     { all ones }
    tyInt8:     if AHigh then AValue := 127 else AValue := -128;
    tySmallInt: if AHigh then AValue := 32767 else AValue := -32768;
    tyInteger:  if AHigh then AValue := 2147483647 else AValue := -2147483648;
    tyInt64:
      if AHigh then AValue := 9223372036854775807
      else AValue := -9223372036854775807 - 1;
  else
    Result := False;
  end;
end;

{ Format(F, [A, B]): the runtime reads a block of (tag, value) pairs, tag 0
  for an integer and 1 for a string.  The block is a slot of the frame; a
  string element or a format string the expression owns is held until the
  call returns. }
function TLowerCalls.LowerFormat(ACall: TFuncCallExpr): TMirOperand;
var
  Elems: TObjectList;
  First, N, I, Mark, Tag: Int;
  Fmt, V, Block: TMirOperand;
  Arg: TASTExpr;
  Slot: string;
begin
  if (ACall.Args.Count = 2) and (ACall.Args.Items[1] is TArrayLiteralExpr) then
  begin
    Elems := TArrayLiteralExpr(ACall.Args.Items[1]).Elements;
    First := 0;
  end
  else
  begin
    Elems := ACall.Args;
    First := 1;
  end;
  N := Elems.Count - First;
  Mark := FHeld.Count;
  Fmt := StringOperand(TASTExpr(ACall.Args.Items[0]));
  if N = 0 then
    Result := B.R(B.Call('_StringFormatN', mtPtr,
      [Fmt, B.Imm(0, mtPtr), B.Imm(0, mtI64)]), mtPtr)
  else
  begin
    { a block of this size no Format is filling, or a new one }
    Slot := '';
    for I := FFreeFmt.Count - 1 downto 0 do
      if Pos(IntToStr(N) + '|', FFreeFmt.Strings[I]) = 0 then
      begin
        Slot := Copy(FFreeFmt.Strings[I], Length(IntToStr(N)) + 1, 64);
        FFreeFmt.Delete(I);
        Break;
      end;
    if Slot = '' then
    begin
      Inc(FFormats);
      Slot := 'fmt' + IntToStr(FFormats);
      B.AddSlot(Slot, 16 * N, 8);
    end;
    for I := 0 to N - 1 do
    begin
      Arg := TASTExpr(Elems.Items[First + I]);
      if Arg.ResolvedType = nil then
        Unsupported('Format argument of an unresolved type');
      if Arg.ResolvedType.Kind = tyString then
      begin
        Tag := 1;
        V := StringOperand(Arg);
      end
      else if Arg.ResolvedType.Kind = tyBoolean then
      begin
        Tag := 0;
        V := LowerExpr(Arg);
        if V.Typ <> mtI8 then
          Unsupported('Format argument of another type');
        V := B.R(B.Convert(moZExt, mtI64, V), mtI64);
      end
      else if KindOf(Arg.ResolvedType) = vkInt then
      begin
        Tag := 0;
        V := LowerInt(Arg, 'Format argument');
      end
      else if Arg.ResolvedType.Kind in [tyDouble, tySingle] then
      begin
        { a 64-bit float goes as its bits, a 32-bit one widened }
        Tag := 2;
        V := LowerFloat(Arg, 'Format argument');
      end
      else
        Unsupported('Format argument of another type');
      Block := B.R(B.SlotAddr(Slot), mtPtr);
      if I > 0 then
        Block := B.R(B.Binary(moAdd, mtPtr, Block, B.Imm(16 * I, mtPtr)), mtPtr);
      B.Store(mtI64, B.Imm(Tag, mtI64), Block);
      B.Store(V.Typ, V, B.R(B.Binary(moAdd, mtPtr, Dup(Block), B.Imm(8, mtPtr)), mtPtr));
    end;
    Result := B.R(B.Call('_StringFormatN', mtPtr,
      [Fmt, B.R(B.SlotAddr(Slot), mtPtr), B.Imm(N, mtI64)]), mtPtr);
    FFreeFmt.Add(IntToStr(N) + '|' + Slot);
  end;
  DropTemps(Mark);
  Result := FreshString(Result.Reg);
end;

function TLowerCalls.LowerBuiltin(ACall: TFuncCallExpr; out AFresh: Boolean): TMirOperand;
var
  Arg, Arg2, Arg3: TMirOperand;
  ArgType, ArrType: TTypeDesc;
  Mark, Tmp: Int;
  Bound: Int64;
  Name, Rtl: string;
begin
  Result := nil;
  AFresh := False;
  Name := LowerCase(ACall.Name);
  ArgType := TASTExpr(ACall.Args.Items[0]).ResolvedType;
  Mark := FHeld.Count;
  if IsBuiltinCall(ACall, 'string') and (ACall.Args.Count = 1) and (ArgType <> nil) and
     (ArgType.Kind = tyPChar) and (ACall.ResolvedType <> nil) and
     (ACall.ResolvedType.Kind = tyString) then
  begin
    { the characters up to the zero, copied into a string the runtime makes }
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (Arg.Typ <> mtPtr) then
      Unsupported('string made from a call''s result');
    Result := FreshString(B.Call('_StringFromPChar', mtPtr, [Arg]));
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and ((Name = 'trunc') or (Name = 'round')) and
     (ACall.Args.Count = 1) and (ArgType <> nil) and (ArgType.Kind in [tyDouble, tySingle]) and
     (KindOf(ACall.ResolvedType) = vkInt) and (ByteSizeOf(ACall.ResolvedType) = 8) then
  begin
    { towards zero, or to the nearest with ties to even.  A 32-bit float
      is widened first, which changes nothing: every one of them is a
      64-bit float too, so the integer is the one upstream's 32-bit
      conversion gives }
    Arg := LowerFloat(TASTExpr(ACall.Args.Items[0]), ACall.Name);
    if Name = 'trunc' then
      Exit(B.R(B.Convert(moFPToSI, mtI64, Arg), mtI64));
    Exit(B.R(B.Convert(moFPRound, mtI64, Arg), mtI64));
  end;
  if ACall.IsTypeCast and (ACall.Args.Count = 1) and (ACall.ResolvedType <> nil) and
     (ACall.ResolvedType.Kind = tySingle) then
  begin
    { Float32(X): the 64-bit value rounded to 32 bits, or X itself }
    if (ArgType <> nil) and (ArgType.Kind = tySingle) then
    begin
      Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if FOwned or (Result.Typ <> mtF32) then
        Unsupported('cast to ' + ACall.Name);
      Exit;
    end;
    Arg := LowerFloat(TASTExpr(ACall.Args.Items[0]), 'cast to ' + ACall.Name);
    Exit(B.R(B.Convert(moFPTrunc, mtF32, Arg), mtF32));
  end;
  if ACall.IsTypeCast and (ACall.Args.Count = 1) and (ACall.ResolvedType <> nil) and
     (ACall.ResolvedType.Kind = tyDouble) then
    { Float64(X): X itself, or the integer converted }
    Exit(LowerFloat(TASTExpr(ACall.Args.Items[0]), 'cast to ' + ACall.Name));
  if (not ACall.IsTypeCast) and (Name = 'format') then
  begin
    Result := LowerFormat(ACall);
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (ACall.Args.Count = 3) and (Name = 'posex') and
     (TASTExpr(ACall.Args.Items[2]).ResolvedType <> nil) and
     (TASTExpr(ACall.Args.Items[2]).ResolvedType.Kind = tyInt64) then
  begin
    { what is looked for, where, and from which index on }
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    Result := LowerInt(TASTExpr(ACall.Args.Items[2]), 'PosEx');
    Result := B.R(B.Call('_StringPosEx', mtI64, [Arg, Arg2, Result]), mtI64);
    DropTemps(Mark);
    Exit;
  end;
  if (not ACall.IsTypeCast) and (ACall.Args.Count = 2) and
     ((Name = 'sametext') or (Name = 'pos')) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    if Name = 'sametext' then
      Result := B.R(B.Call('_StringSameText', mtI8, [Arg, Arg2]), mtI8)
    else
      Result := B.R(B.Call('_StringPos', mtI64, [Arg, Arg2]), mtI64);
    DropTemps(Mark);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'CompareStr') or IsBuiltinCall(ACall, 'CompareText') then
    if ACall.Args.Count = 2 then
    begin
      { the runtime answers a 32-bit integer }
      Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
      Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
      if Name = 'comparestr' then Rtl := '_StringCompare' else Rtl := '_StringCompareText';
      Result := B.R(B.Call(Rtl, mtI64, [Arg, Arg2]), mtI64);
      DropTemps(Mark);
      Result := B.R(B.Convert(moSExt, mtI64, Low32(Result)), mtI64);
      Exit;
    end;
  if (IsBuiltinCall(ACall, 'ProcessRunning') or IsBuiltinCall(ACall, 'ProcessExitCode') or
      IsBuiltinCall(ACall, 'ProcessReadOutput')) and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tyPointer) then
  begin
    { the handle ProcessCreate gave }
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (Arg.Typ <> mtPtr) then
      Unsupported(ACall.Name + ' of something that is not a plain pointer');
    if Name = 'processrunning' then
      Result := B.R(B.Call('_ProcessRunning', mtI8, [Arg]), mtI8)
    else if Name = 'processexitcode' then
    begin
      Result := B.R(B.Call('_ProcessExitCode', mtI64, [Arg]), mtI64);
      Result := B.R(B.Convert(moSExt, mtI64, Low32(Result)), mtI64);
    end
    else
    begin
      Result := FreshString(B.Call('_ProcessReadOutput', mtPtr, [Arg]));
      AFresh := True;
    end;
    Exit;
  end;
  if IsBuiltinCall(ACall, 'RenameFile') and (ACall.Args.Count = 2) and
     (ArgType <> nil) and (ArgType.Kind = tyString) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType <> nil) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType.Kind = tyString) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    Result := B.R(B.Call('_RenameFile', mtI8, [Arg, Arg2]), mtI8);
    DropTemps(Mark);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'ForceDirectories') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Result := B.R(B.Call('_ForceDirectories', mtI8, [Arg]), mtI8);
    DropTemps(Mark);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'Assigned') and (ACall.Args.Count = 1) and (ArgType <> nil) and
     (ArgType.Kind in [tyClass, tyPointer, tyPChar, tyProcedural]) and (KindOf(ArgType) = vkPtr) then
  begin
    { not nil.  An object a call returned is given up as soon as it has
      been tested, as upstream gives it up }
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if (FOwned and ((ArgType.Kind <> tyClass) or not Arg.IsReg)) or (Arg.Typ <> mtPtr) then
      Unsupported('Assigned of a call''s result');
    if FOwned then
    begin
      Result := B.R(B.Compare(moICmp, mcNe, Dup(Arg), B.Imm(0, mtPtr)), mtI8);
      B.Release(akClass, Arg);
      FOwned := False;
      Exit;
    end;
    Result := B.R(B.Compare(moICmp, mcNe, Arg, B.Imm(0, mtPtr)), mtI8);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'ChangeFileExt') and (ACall.Args.Count = 2) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    Result := B.R(B.Call('_ChangeFileExt', mtPtr, [Arg, Arg2]), mtPtr);
    DropTemps(Mark);
    Result := FreshString(Result.Reg);
    AFresh := True;
    Exit;
  end;
  if IsBuiltinCall(ACall, 'GetTempFileName') and (ACall.Args.Count = 2) and
     (ArgType <> nil) and (ArgType.Kind = tyString) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType <> nil) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType.Kind = tyString) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    Result := B.R(B.Call('_GetTempFileName', mtPtr, [Arg, Arg2]), mtPtr);
    DropTemps(Mark);
    Result := FreshString(Result.Reg);
    AFresh := True;
    Exit;
  end;
  if IsBuiltinCall(ACall, 'Exec') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    { the command's exit code, at full width }
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Result := B.R(B.Call('_Exec', mtI64, [Arg]), mtI64);
    DropTemps(Mark);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'MethodAddress') and (ACall.Args.Count = 2) and
     (ArgType <> nil) and (ArgType.Kind = tyClass) and
     (not (TASTExpr(ACall.Args.Items[1]) is TStringLiteral)) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType <> nil) and
     (TASTExpr(ACall.Args.Items[1]).ResolvedType.Kind = tyString) then
  begin
    { the code of a published method, by name.  A name written in the
      program is one of upstream's own labels, and is left to it. }
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (Arg.Typ <> mtPtr) then
      Unsupported('MethodAddress of an object a call returned');
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    Result := B.R(B.Call('_MethodAddress', mtPtr, [Arg, Arg2]), mtPtr);
    DropTemps(Mark);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'ReallocMem') and (ACall.Args.Count = 2) and
     (ArgType <> nil) and (ArgType.Kind in [tyPointer, tyPChar]) then
  begin
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned or (Arg.Typ <> mtPtr) then
      Unsupported('ReallocMem of something that is not a plain pointer');
    Arg2 := LowerInt(TASTExpr(ACall.Args.Items[1]), 'ReallocMem');
    Exit(B.R(B.Call('_BlaiseReallocMem', mtPtr, [Arg, Arg2]), mtPtr));
  end;
  if IsBuiltinCall(ACall, 'GetMem') and (ACall.Args.Count = 1) then
  begin
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'GetMem');
    Exit(B.R(B.Call('_BlaiseGetMem', mtPtr, [Arg]), mtPtr));
  end;
  if IsBuiltinCall(ACall, 'ParamStr') and (ACall.Args.Count = 1) then
  begin
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'ParamStr');
    Result := FreshString(B.Call('_ParamStr', mtPtr, [Arg]));
    AFresh := True;
    Exit;
  end;
  if IsBuiltinCall(ACall, 'SetCurrentDir') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    { the runtime's routine; a string made for the call is released after
      it, as upstream does (EmitBuiltinStrCall1) }
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Result := B.R(B.Call('_SetCurrentDir', mtI8, [Arg]), mtI8);
    DropTemps(Mark);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'FileAge') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Result := B.R(B.Call('_FileAge', mtI64, [Arg]), mtI64);
    DropTemps(Mark);
    Exit;
  end;
  if (IsBuiltinCall(ACall, 'Abs') or IsBuiltinCall(ACall, 'Sqrt')) and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tySingle) then
  begin
    { of a 32-bit float: widened, worked out and narrowed.  That is what
      upstream does for Abs; for Sqrt it has the 32-bit instruction, whose
      result is this one (a square root rounded to 53 bits and then to 24
      is the root rounded to 24) }
    Arg := LowerFloat(TASTExpr(ACall.Args.Items[0]), ACall.Name);
    if IsBuiltinCall(ACall, 'Abs') then
      Arg := B.R(B.Call('_BlaiseFabs', mtF64, [Arg]), mtF64)
    else
      Arg := B.R(B.Convert(moFSqrt, mtF64, Arg), mtF64);
    Exit(B.R(B.Convert(moFPTrunc, mtF32, Arg), mtF32));
  end;
  if IsBuiltinCall(ACall, 'Abs') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tyDouble) then
  begin
    { the runtime clears the sign bit }
    Arg := LowerFloat(TASTExpr(ACall.Args.Items[0]), 'Abs');
    Exit(B.R(B.Call('_BlaiseFabs', mtF64, [Arg]), mtF64));
  end;
  if IsBuiltinCall(ACall, 'Sqrt') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and ((ArgType.Kind = tyDouble) or (KindOf(ArgType) = vkInt)) then
  begin
    { the processor's own instruction }
    Arg := LowerFloat(TASTExpr(ACall.Args.Items[0]), 'Sqrt');
    Exit(B.R(B.Convert(moFSqrt, mtF64, Arg), mtF64));
  end;
  if (ACall.Args.Count = 1) and (ArgType <> nil) and (ArgType.Kind = tyDouble) and
     (IsBuiltinCall(ACall, 'Ln') or IsBuiltinCall(ACall, 'Cos') or IsBuiltinCall(ACall, 'Sin') or
      IsBuiltinCall(ACall, 'Exp')) then
  begin
    { the runtime's routine of the name }
    Arg := LowerFloat(TASTExpr(ACall.Args.Items[0]), ACall.Name);
    if IsBuiltinCall(ACall, 'Ln') then
      Exit(B.R(B.Call('_BlaiseLn', mtF64, [Arg]), mtF64));
    if IsBuiltinCall(ACall, 'Cos') then
      Exit(B.R(B.Call('_BlaiseCos', mtF64, [Arg]), mtF64));
    if IsBuiltinCall(ACall, 'Sin') then
      Exit(B.R(B.Call('_BlaiseSin', mtF64, [Arg]), mtF64));
    Exit(B.R(B.Call('_BlaiseExp', mtF64, [Arg]), mtF64));
  end;
  if IsBuiltinCall(ACall, 'StrToDouble') and (ACall.Args.Count = 1) and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    { a string made for the call is released after it, as upstream does }
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Result := B.R(B.Call('_StrToDouble', mtF64, [Arg]), mtF64);
    DropTemps(Mark);
    Exit;
  end;
  if IsBuiltinCall(ACall, 'Abs') and (ACall.Args.Count = 1) and
     (KindOf(ArgType) = vkInt) and (ArgType.Kind <> tyUInt32) then
  begin
    { upstream's is a 64-bit one for the 64-bit types and a 32-bit one whose
      result is read unsigned for the others: the same number here, the
      lowest 32-bit integer included (not for a UInt32, which it reads as
      signed) }
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'Abs');
    Tmp := B.Copy(mtI64, Arg);
    Rtl := NewLabel('absneg');
    Name := NewLabel('absdone');
    Branch(B.R(B.Compare(moICmp, mcSLt, B.R(Tmp, mtI64), B.Imm(0, mtI64)), mtI8), Rtl, Name);
    StartBlock(Rtl);
    B.CopyTo(Tmp, mtI64,
      B.R(B.Binary(moSub, mtI64, B.Imm(0, mtI64), B.R(Tmp, mtI64)), mtI64));
    Jump(Name);
    StartBlock(Name);
    Exit(B.R(Tmp, mtI64));
  end;
  if IsBuiltinCall(ACall, 'Assigned') and (ACall.Args.Count = 1) then
  begin
    { whether the value is not nil: of a 'procedure of object', its first
      word, the routine }
    if IsRefProc(ArgType) then
      Arg := B.R(B.Load(mtPtr, ClosurePlace(TASTExpr(ACall.Args.Items[0]),
        'Assigned of a closure that is not a variable or a field')), mtPtr)
    else if IsMethodPtr(ArgType) then
      Arg := B.R(B.Load(mtPtr, MethodPtrPlace(TASTExpr(ACall.Args.Items[0]))), mtPtr)
    else
    begin
      if (ArgType = nil) or (KindOf(ArgType) <> vkPtr) then
        Unsupported('Assigned of something that is not a pointer');
      Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if (FOwned and ((ArgType.Kind <> tyClass) or not Arg.IsReg)) or (Arg.Typ <> mtPtr) then
        Unsupported('Assigned of a call''s result');
      if FOwned then
      begin
        Result := B.R(B.Compare(moICmp, mcNe, Dup(Arg), B.Imm(0, mtPtr)), mtI8);
        B.Release(akClass, Arg);
        FOwned := False;
        Exit;
      end;
    end;
    Exit(B.R(B.Compare(moICmp, mcNe, Arg, B.Imm(0, mtPtr)), mtI8));
  end;
  if IsBuiltinCall(ACall, 'UpCase') and (ACall.Args.Count = 1) then
  begin
    { of a string, its first byte.  A string made for the occasion is given
      back once the byte is read; upstream never releases it (UPSTREAM.md) }
    if (ArgType <> nil) and ArgType.IsString() then
    begin
      Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if FOwned then
        HoldTemp(Arg, ArgType);
      Arg := B.R(B.Call('_OrdAt', mtI64, [Arg, B.Imm(0, mtI64)]), mtI64);
      DropTemps(Mark);
    end
    else
      Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'UpCase');
    Result := FreshString(B.Call('_UpCase', mtPtr, [Arg]));
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (ACall.Args.Count = 3) and (Name = 'copy') and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := LowerInt(TASTExpr(ACall.Args.Items[1]), 'Copy');
    Arg3 := LowerInt(TASTExpr(ACall.Args.Items[2]), 'Copy');
    Result := B.R(B.Call('_StringCopy', mtPtr, [Arg, Arg2, Arg3]), mtPtr);
    DropTemps(Mark);
    Result := FreshString(Result.Reg);
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (ACall.Args.Count = 2) and (Name = 'ordat') and
     (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    { the byte at an index, or what the runtime answers outside the string }
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := LowerInt(TASTExpr(ACall.Args.Items[1]), 'OrdAt');
    Result := B.R(B.Call('_OrdAt', mtI64, [Arg, Arg2]), mtI64);
    DropTemps(Mark);
    Exit;
  end;
  if IsIndexCheck(ACall) and (ACall.Args.Count = 3) and
     (ACall.Args.Items[1] is TIntLiteral) and (ACall.Args.Items[2] is TIntLiteral) then
  begin
    { the index of a static array, checked: its value is the index.  One
      unsigned compare of index - low against high - low rejects an index
      below the low bound too. }
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'array index');
    Rtl := NewLabel('rngfail');
    Name := NewLabel('rngok');
    Branch(B.R(B.Compare(moICmp, mcULe,
      B.R(B.Binary(moSub, mtI64, Dup(Arg),
        B.Imm(TIntLiteral(ACall.Args.Items[1]).Value, mtI64)), mtI64),
      B.Imm(TIntLiteral(ACall.Args.Items[2]).Value - TIntLiteral(ACall.Args.Items[1]).Value,
        mtI64)), mtI8), Name, Rtl);
    StartBlock(Rtl);
    B.CallList('_Raise_RangeError', mtVoid, FNoArgs);
    Jump(Name);
    StartBlock(Name);
    Exit(Dup(Arg));
  end;
  if IsIndexCheck(ACall) and (ACall.Args.Count = 2) then
  begin
    { the index of an open array, checked against the last one the caller
      handed over: unsigned, below the last plus one }
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'array index');
    Arg2 := LowerInt(TASTExpr(ACall.Args.Items[1]), 'last index');
    Rtl := NewLabel('rngfail');
    Name := NewLabel('rngok');
    Branch(B.R(B.Compare(moICmp, mcULt, Dup(Arg),
      B.R(B.Binary(moAdd, mtI64, Arg2, B.Imm(1, mtI64)), mtI64)), mtI8), Name, Rtl);
    StartBlock(Rtl);
    B.CallList('_Raise_RangeError', mtVoid, FNoArgs);
    Jump(Name);
    StartBlock(Name);
    Exit(Dup(Arg));
  end;
  if ACall.Args.Count <> 1 then
    Unsupported('call to built-in or unresolved routine ' + ACall.Name);
  if (not ACall.IsTypeCast) and ((Name = 'high') or (Name = 'low')) and
     OrdinalBound(ArgType, Name = 'high', Bound) then
  begin
    { the bound of an ordinal type, or of a value's type: a constant, the
      operand not evaluated }
    if KindOf(ArgType) = vkBool then
      Exit(B.Imm(Bound, mtI8));
    Exit(B.Imm(Bound, mtI64));
  end;
  if (not ACall.IsTypeCast) and (ArgType <> nil) and (ArgType.Kind = tyOpenArray) and
     ((Name = 'length') or (Name = 'high') or (Name = 'low')) then
  begin
    { an open array carries its last index }
    if Name = 'low' then
      Exit(B.Imm(0, mtI64));
    Result := B.R(B.Copy(mtI64, B.R(OpenArrayVar(TASTExpr(ACall.Args.Items[0])).High, mtI64)), mtI64);
    if Name = 'length' then
      Result := B.R(B.Binary(moAdd, mtI64, Result, B.Imm(1, mtI64)), mtI64);
    Exit;
  end;
  if (not ACall.IsTypeCast) and (ArgType <> nil) and
     (ArgType.Kind in [tyDynArray, tyStaticArray]) and
     ((Name = 'length') or (Name = 'high') or (Name = 'low')) then
  begin
    if ArgType.Kind = tyStaticArray then
    begin
      { constants: the array is not looked at }
      if Name = 'high' then
        Exit(B.Imm(TStaticArrayTypeDesc(ArgType).HighBound, mtI64));
      if Name = 'low' then
        Exit(B.Imm(TStaticArrayTypeDesc(ArgType).LowBound, mtI64));
      Exit(B.Imm(TStaticArrayTypeDesc(ArgType).HighBound -
        TStaticArrayTypeDesc(ArgType).LowBound + 1, mtI64));
    end;
    if Name = 'low' then
      Exit(B.Imm(0, mtI64));
    if ((ACall.Args.Items[0] is TFuncCallExpr) or (ACall.Args.Items[0] is TMethodCallExpr)) and
       (ArgType.Kind = tyDynArray) then
    begin
      { an array a call returned: measured, then given back }
      Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if (not FOwned) or (Arg.Typ <> mtPtr) then
        Unsupported('Length of an array of a kind not covered');
      Result := B.R(B.Call('_DynArrayLength', mtI64, [Dup(Arg)]), mtI64);
      B.Release(akDynArray, Arg);
      FOwned := False;
      if Name = 'high' then
        Result := B.R(B.Binary(moSub, mtI64, Result, B.Imm(1, mtI64)), mtI64);
      Exit;
    end;
    Arg := ArrayStorage(TASTExpr(ACall.Args.Items[0]), ArrType);
    Result := B.R(B.Call('_DynArrayLength', mtI64, [B.R(B.Load(mtPtr, Arg), mtPtr)]), mtI64);
    if Name = 'high' then
      Result := B.R(B.Binary(moSub, mtI64, Result, B.Imm(1, mtI64)), mtI64);
    Exit;
  end;
  if (not ACall.IsTypeCast) and (Name = 'sizeof') then
  begin
    { a constant: the operand is not evaluated }
    if ArgType = nil then
      Unsupported('SizeOf of something with no type');
    Exit(B.Imm(ArgType.ByteSize(), mtI64));
  end;
  if (not ACall.IsTypeCast) and (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    { the runtime's path and file routines over one string }
    Rtl := '';
    if Name = 'includetrailingpathdelimiter' then Rtl := '_IncludeTrailingPathDelimiter'
    else if Name = 'excludetrailingpathdelimiter' then Rtl := '_ExcludeTrailingPathDelimiter'
    else if Name = 'extractfilepath' then Rtl := '_ExtractFilePath'
    else if Name = 'extractfilename' then Rtl := '_ExtractFileName'
    else if Name = 'extractfiledir' then Rtl := '_ExtractFileDir'
    else if Name = 'extractfileext' then Rtl := '_ExtractFileExt'
    else if Name = 'readfile' then Rtl := '_ReadFile'
    else if Name = 'listdir' then Rtl := '_ListDir'
    else if (Name = 'getenvironmentvariable') or (Name = 'getenvvar') then Rtl := '_GetEnvVar';
    if Rtl <> '' then
    begin
      if (ACall.ResolvedType = nil) or (ACall.ResolvedType.Kind <> tyString) then
        Unsupported(ACall.Name + ' that does not give a string');
      Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
      Result := B.R(B.Call(Rtl, mtPtr, [Arg]), mtPtr);
      DropTemps(Mark);
      Result := FreshString(Result.Reg);
      AFresh := True;
      Exit;
    end;
    if (Name = 'fileexists') or (Name = 'directoryexists') then
    begin
      { the runtime answers 0 or 1 }
      if KindOf(ACall.ResolvedType) <> vkBool then
        Unsupported(ACall.Name + ' that does not give a Boolean');
      Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
      if Name = 'fileexists' then Rtl := '_FileExists' else Rtl := '_DirectoryExists';
      Result := B.R(B.Call(Rtl, mtI8, [Arg]), mtI8);
      DropTemps(Mark);
      Exit;
    end;
  end;
  if (not ACall.IsTypeCast) and
     ((Name = 'uppercase') or (Name = 'lowercase') or (Name = 'trim')) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    if Name = 'uppercase' then
      Result := B.R(B.Call('_StringUpperCase', mtPtr, [Arg]), mtPtr)
    else if Name = 'lowercase' then
      Result := B.R(B.Call('_StringLowerCase', mtPtr, [Arg]), mtPtr)
    else
      Result := B.R(B.Call('_StringTrim', mtPtr, [Arg]), mtPtr);
    DropTemps(Mark);
    Result := FreshString(Result.Reg);
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (Name = 'doubletostr') and (ACall.Args.Count = 1) and
     (KindOf(ArgType) in [vkFloat, vkF32]) then
  begin
    Arg := LowerFloat(TASTExpr(ACall.Args.Items[0]), 'DoubleToStr');
    Result := FreshString(B.Call('_DoubleToStr', mtPtr, [Arg]));
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (Name = 'gettempfilename') and (ACall.Args.Count = 2) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    Arg2 := StringOperand(TASTExpr(ACall.Args.Items[1]));
    Result := B.R(B.Call('_GetTempFileName', mtPtr, [Arg, Arg2]), mtPtr);
    DropTemps(Mark);
    Result := FreshString(Result.Reg);
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (Name = 'int64tostr') and (ArgType <> nil) and
     (ArgType.Kind = tyInt64) then
  begin
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'Int64ToStr');
    Result := FreshString(B.Call('_Int64ToStr', mtPtr, [Arg]));
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (Name = 'inttostr') and (KindOf(ArgType) = vkInt) then
  begin
    { the runtime's 32-bit routine reads the low half of its argument }
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'IntToStr');
    if ArgType.Kind in [tyInt64, tyUInt32] then
      Result := B.R(B.Call('_Int64ToStr', mtPtr, [Arg]), mtPtr)
    else if ArgType.Kind = tyUInt64 then
      Result := B.R(B.Call('_UInt64ToStr', mtPtr, [Arg]), mtPtr)
    else
      Result := B.R(B.Call('_IntToStr', mtPtr, [Arg]), mtPtr);
    Result := FreshString(Result.Reg);
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and (Name = 'chr') and (KindOf(ArgType) = vkInt) and
     (ACall.ResolvedType <> nil) and (ACall.ResolvedType.Kind = tyString) then
  begin
    Arg := LowerInt(TASTExpr(ACall.Args.Items[0]), 'Chr');
    Result := FreshString(B.Call('_Chr', mtPtr, [Arg]));
    AFresh := True;
    Exit;
  end;
  if (not ACall.IsTypeCast) and ((Name = 'strtoint') or (Name = 'strtoint64')) then
  begin
    Arg := StringOperand(TASTExpr(ACall.Args.Items[0]));
    if Name = 'strtoint' then
      Result := B.R(B.Convert(moSExt, mtI64,
        B.R(B.Call('_StrToIntChecked', mtI32, [Arg]), mtI32)), mtI64)
    else
      Result := B.R(B.Call('_StrToInt64Checked', mtI64, [Arg]), mtI64);
    DropTemps(Mark);
    Exit;
  end;
  if ACall.IsTypeCast then
  begin
    { a cast between integer types re-extends the value from the target }
    if (ArgType <> nil) and (ACall.ResolvedType <> nil) and
       (ArgType.Kind in [tyClass, tyPointer, tyPChar, tyNil]) and
       (ACall.ResolvedType.Kind in [tyClass, tyPointer, tyPChar]) then
    begin
      { between class references and pointers the value is the same }
      Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if FOwned then
      begin
        { the same object, with the reference the call handed over: upstream
          sees it so only for a cast spelled with the class's own name
          (ArcExprOwnsRef); under another name it never releases it }
        if (ACall.ResolvedType.Kind <> tyClass) or (ArgType.Kind <> tyClass) or
           (not SameText(ACall.Name, ACall.ResolvedType.Name)) or
           not ArcExprOwnsRef(ACall) then
          Unsupported('cast of a call''s result to ' + ACall.Name);
        FCastOwned := True;
      end;
      Exit;
    end;
    if (ArgType <> nil) and (ACall.ResolvedType <> nil) and
       (ArgType.Kind in [tyClass, tyPointer, tyPChar]) and
       (ACall.ResolvedType.Kind in [tyInt64, tyUInt64]) then
    begin
      { an address taken as a 64-bit integer }
      Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if FOwned or (Result.Typ <> mtPtr) then
        Unsupported('cast of a call''s result to ' + ACall.Name);
      if Result.IsReg then
        Result := B.R(B.Convert(moBitcast, mtI64, Result), mtI64)
      else
        Result := B.Imm(Result.Value, mtI64);
      Exit;
    end;
    if (ArgType <> nil) and (ACall.ResolvedType <> nil) and IsIntf(ArgType) and
       (ACall.ResolvedType.Kind = tyClass) then
    begin
      { an interface taken as the object behind it }
      Result := IntfObject(TASTExpr(ACall.Args.Items[0]), 'cast of an interface to ' + ACall.Name);
      Exit;
    end;
    if (ArgType <> nil) and (ACall.ResolvedType <> nil) and (KindOf(ArgType) = vkInt) and
       (ArgType.ByteSize() = 8) and (ACall.ResolvedType.Kind in [tyPointer, tyPChar, tyClass]) then
    begin
      Result := LowerInt(TASTExpr(ACall.Args.Items[0]), 'cast');
      if Result.IsReg then
        Result := B.R(B.Convert(moBitcast, mtPtr, Result), mtPtr)
      else
        Result := B.Imm(Result.Value, mtPtr);
      Exit;
    end;
    if (ArgType <> nil) and (ACall.ResolvedType <> nil) and
       ((ArgType.Kind = tyProcedural) or (ACall.ResolvedType.Kind = tyProcedural)) and
       (KindOf(ArgType) = vkPtr) and (KindOf(ACall.ResolvedType) = vkPtr) and
       (not IsManaged(ArgType)) and (not IsManaged(ACall.ResolvedType)) then
    begin
      { a routine's address taken as a pointer, or a pointer as one: the
        same word }
      Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if FOwned or (Result.Typ <> mtPtr) then
        Unsupported('cast of a call''s result to ' + ACall.Name);
      Exit;
    end;
    if (ArgType <> nil) and (ArgType.Kind = tyPointer) and (KindOf(ACall.ResolvedType) = vkInt) then
    begin
      { an address taken as an integer: the word, cut to the integer's width }
      Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
      if FOwned or (Result.Typ <> mtPtr) then
        Unsupported('cast to ' + ACall.Name);
      if Result.IsReg then
        Result := B.R(B.Convert(moBitcast, mtI64, Result), mtI64)
      else
        Result := B.Imm(Result.Value, mtI64);
      Result := Narrow(Result, ACall.ResolvedType);
      Exit;
    end;
    if (KindOf(ArgType) <> vkInt) or (KindOf(ACall.ResolvedType) <> vkInt) then
      Unsupported('cast to ' + ACall.Name);
    Result := Narrow(LowerExpr(TASTExpr(ACall.Args.Items[0])), ACall.ResolvedType);
  end
  else if SameText(ACall.Name, 'Length') and (ArgType <> nil) and (ArgType.Kind = tyString) then
  begin
    Mark := FHeld.Count;
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned then
      HoldTemp(Arg, ArgType);
    Result := B.R(B.Call('_StringLength', mtI64, [Arg]), mtI64);
    DropTemps(Mark);
  end
  else if SameText(ACall.Name, 'PChar') and (ArgType <> nil) and
          (ArgType.Kind in [tyPointer, tyPChar, tyNil, tyString]) then
  begin
    { the same address: of a string, where its bytes start.  A string a
      call made on the way lives until the statement ends, so that the
      address is good for as long as the statement uses it; upstream never
      releases it (UPSTREAM.md) }
    Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if FOwned and (ArgType.Kind <> tyString) then
      Unsupported('PChar of a call''s result');
    if FOwned then
    begin
      HoldForStatement(Result, ArgType);
      FOwned := False;
    end;
  end
  else if SameText(ACall.Name, 'Pointer') and (ArgType <> nil) and
          (KindOf(ArgType) = vkInt) and (ArgType.ByteSize() = 8) then
  begin
    { a 64-bit integer taken as an address }
    Result := LowerInt(TASTExpr(ACall.Args.Items[0]), 'Pointer');
    if Result.IsReg then
      Result := B.R(B.Convert(moBitcast, mtPtr, Result), mtPtr)
    else
      Result := B.Imm(Result.Value, mtPtr);
  end
  else if SameText(ACall.Name, 'Pointer') and
          (((ArgType <> nil) and (ArgType.Kind in [tyClass, tyPointer, tyPChar, tyNil, tyString,
             tyMetaClass])) or
           { a routine's address kept in a variable: one word, the address }
           ((ArgType <> nil) and (ArgType.Kind = tyProcedural) and (not IsRefProc(ArgType)) and
            (not IsMethodPtr(ArgType)) and (KindOf(ArgType) = vkPtr) and
            (ACall.Args.Items[0] is TIdentExpr)) or
           ((ACall.Args.Items[0] is TAddrOfExpr) and
            (TAddrOfExpr(ACall.Args.Items[0]).ResolvedFreeRoutine <> nil))) then
  begin
    Result := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    { an object or a string a call returned (or a string just built) is
      never given back by upstream when it is taken as an address, and the
      same is done here }
    if FOwned and not ((ArgType <> nil) and (ArgType.Kind in [tyClass, tyString])) then
      Unsupported('cast of a call''s result to Pointer');
    LoseFresh(Result);
    FCallOwned := False;
    FOwned := False;
  end
  else if SameText(ACall.Name, 'Ord') and (ACall.Args.Items[0] is TStringLiteral) and
          (Length(TStringLiteral(ACall.Args.Items[0]).Value) = 1) then
    Result := B.Imm(Ord(TStringLiteral(ACall.Args.Items[0]).Value[0]), mtI64)
  else if SameText(ACall.Name, 'Ord') then
  begin
    Arg := LowerExpr(TASTExpr(ACall.Args.Items[0]));
    if (ArgType <> nil) and (ArgType.Kind = tyBoolean) and (Arg.Typ = mtI8) then
      Result := B.R(B.Convert(moZExt, mtI64, Arg), mtI64)
    else if (ArgType <> nil) and (ArgType.Kind = tyEnum) and (Arg.Typ = mtI64) then
    begin
      { an enumeration's ordinal may be negative }
      if Arg.IsReg then
        Result := B.R(B.Convert(moSExt, mtI64, Low32(Arg)), mtI64)
      else
        Result := B.Imm(WrapConst(Arg.Value, 4, False), mtI64);
    end
    else if (KindOf(ArgType) = vkInt) and (Arg.Typ = mtI64) then
      Result := Narrow(Arg, ArgType)
    else
      Unsupported('Ord of a non-ordinal');
  end
  else
    Unsupported('call to built-in or unresolved routine ' + ACall.Name);
end;

end.
