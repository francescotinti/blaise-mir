{ blaise-mir — lowering: statements. }
unit mir.lower.stmt;

{ Statements: assignments, loops, case, try, raise. }

interface

uses
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen, blaise.codegen.arcshapes,
  mir.types, mir.instr, mir.build, mir.lower.base, mir.lower.expr;

type
  TLowerStmt = class(TLowerExpr)
  protected
    procedure LowerFieldAssignment(AStmt: TFieldAssignment);
    procedure WeakIntfStore(APlace: Int; AExpr: TASTExpr);
    function IntfDiscardPlace: Int;
    procedure IntfDiscard(APlace: Int);
    procedure WeakStore(AAddr, AValue: TMirOperand; AOwned: Boolean);
    procedure LowerAssignment(AStmt: TAssignment);
    procedure StoreElement(AField: TFieldAssignment; ASub: TStaticSubscriptAssign);
    procedure LowerSetLength(ACall: TProcCall);
    function IsRecordCall(AExpr: TASTExpr): Boolean;
    function CallAliasesDest(AExpr: TASTExpr; const AName: string; AIsGlobal: Boolean): Boolean;
    procedure AssignIntf(AObj, ATab: Int; AExpr: TASTExpr; ACallOk: Boolean; AIntf: TTypeDesc);
    procedure CallInto(AAddr: TMirOperand; ACall: TASTExpr);
    procedure CallViaTemp(AAddr: TMirOperand; AType: TTypeDesc; ACall: TASTExpr);
    procedure LowerWrite(ACall: TProcCall; ANewline: Boolean);
    procedure LowerIncDec(ACall: TProcCall; AIsInc: Boolean);
    procedure LowerFor(AStmt: TForStmt);
    procedure LowerCaseStmt(AStmt: TCaseStmt);
    procedure NoteLoop;
    procedure PopExcFrame;
    procedure LeaveTries(ADepth: Int);
    procedure LowerFinally(ABody: TCompoundStmt);
    procedure ReleaseTempsSince(AFirst, ALast: Int);
    function BeginTry(AFinally: TCompoundStmt; out AHandler: string): Int;
    procedure LowerTryFinally(AStmt: TTryFinallyStmt);
    procedure LowerTryExcept(AStmt: TTryExceptStmt);
    procedure LowerFree(AStmt: TMethodCallStmt);
    procedure LowerVarDecl(AStmt: TVarDeclStmt);
    procedure LowerForInIndexed(AStmt: TForInStmt);
    procedure LowerForInString(AStmt: TForInStmt);
    procedure LowerForInEnum(AStmt: TForInStmt);
    procedure LowerRaise(AStmt: TRaiseStmt);
    procedure LowerStmts(AStmts: TObjectList);
    procedure LowerStmt(AStmt: TASTStmt);
    procedure LowerOneStmt(AStmt: TASTStmt);
  private
    FQuietLine: Boolean;   { the next statement marks no line }
  end;

implementation


{ Obj.Field := Value: the value is evaluated before the object. }
procedure TLowerStmt.LowerFieldAssignment(AStmt: TFieldAssignment);
var
  Value, Recv: TMirOperand;
  Owned: Boolean;
  RecvType, ArrT, PT: TTypeDesc;
  Base: TFieldInfo;
  ArrR, Mark, VT, Fn: Int;
begin
  if AStmt.SetterCall <> nil then
  begin
    { the setter's call is this statement, not another line of the source }
    FQuietLine := True;
    LowerStmt(AStmt.SetterCall);
    Exit;
  end;
  if (AStmt.PropWriteInfo <> nil) and (AStmt.PropIndexExpr = nil) and (AStmt.FieldInfo = nil) and
     (not AStmt.IsElemWrite) and (not AStmt.IsClassVarWrite) and (AStmt.ObjExpr <> nil) and
     (AStmt.ObjExpr.ResolvedType <> nil) and (AStmt.ObjExpr.ResolvedType.Kind = tyClass) and
     (AStmt.PropOwnerDesc <> nil) and (AStmt.PropWriteInfo.WriteMethod <> '') then
  begin
    { A setter upstream could not turn into a method call: its declaration
      is in a unit this one reaches only through another.  Upstream's own
      lowering of the write, followed here: the value first, then the
      object, then the setter by its symbol or through the vtable.  The
      object is read as it is; one a call handed over is kept until the
      statement ends.  A string a call made is kept for the call.  Upstream
      passes any other value a call made without giving its reference
      back: that form is left to upstream. }
    PT := AStmt.PropWriteInfo.TypeDesc;
    if (PT = nil) or not ((PT.Kind in [tyString, tyClass]) or (KindOf(PT) in [vkInt, vkBool])) then
      Unsupported('property ' + AStmt.FieldName + ' written through a setter, of a type not covered');
    Mark := FHeld.Count;
    Value := LowerValueOf(AStmt.Expr, PT);
    if FOwned then
    begin
      if PT.Kind <> tyString then
        Unsupported('property ' + AStmt.FieldName + ' written what a call made, through a setter');
      HoldTemp(Value, PT);
    end;
    Recv := LowerExpr(AStmt.ObjExpr);
    if FOwned then
      HoldForStatement(Dup(Recv), AStmt.ObjExpr.ResolvedType);
    FOwned := False;
    if AStmt.PropAccessorVSlot >= 0 then
    begin
      VT := B.Load(mtPtr, Dup(Recv));
      Fn := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(VT, mtPtr),
        B.Imm((AStmt.PropAccessorVSlot + 1) * 8, mtPtr)), mtPtr));
      B.CallInd(B.R(Fn, mtPtr), mtVoid, [Recv, Value]);
    end
    else
      B.Call(ClassStem(AStmt.PropOwnerDesc) + '_' + CodegenMangle(AStmt.PropWriteInfo.WriteMethod),
        mtVoid, [Recv, Value]);
    DropTemps(Mark);
    Exit;
  end;
  if AStmt.IsClassVarWrite and (AStmt.ClassVarEmitName <> '') and (AStmt.ClassVarLhsType <> nil) and
     (FEnv <> nil) and FEnv.HasSymbol(AStmt.ClassVarEmitName) then
  begin
    Value := LowerValueOf(AStmt.Expr, AStmt.ClassVarLhsType);
    Owned := FOwned;
    StoreAt(B.R(B.SymAddr(AStmt.ClassVarEmitName), mtPtr), AStmt.ClassVarLhsType, Value, Owned,
      False, 'assignment to a static variable');
    Exit;
  end;
  if AStmt.IsElemWrite and (AStmt.PropIndexExpr <> nil) and (AStmt.PropWriteInfo = nil) then
  begin
    StoreElement(AStmt, nil);
    Exit;
  end;
  if (AStmt.PropIndexExpr <> nil) or AStmt.IsElemWrite or AStmt.IsClassVarWrite or
     (AStmt.FieldInfo = nil) or
     (AStmt.IsGlobal and (AStmt.IsImplicitSelf or (AStmt.ObjExpr <> nil))) then
    Unsupported('assignment to member ' + AStmt.FieldName + ' of a kind not covered');
  if AStmt.FieldInfo.IsWeak and IsIntf(AStmt.FieldInfo.TypeDesc) then
  begin
    { a weak interface field: the place first, then what it is given }
    Base := nil;
    if AStmt.IsImplicitSelf then
      Base := AStmt.ImplicitBaseInfo;
    Recv := LowerReceiver(AStmt.RecordName, AStmt.ObjExpr, Base, RecvType,
      GlobalKind(AStmt.IsGlobal, AStmt.IsClassAccess));
    if FOwned or FRecvRecord or not PlaceHolds(RecvType, AStmt.IsClassAccess) then
      Unsupported('weak field ' + AStmt.FieldName);
    WeakIntfStore(B.Copy(mtPtr, FieldAddr(Recv, AStmt.FieldInfo)), AStmt.Expr);
    Exit;
  end;
  if AStmt.FieldInfo.IsWeak and
     ((AStmt.FieldInfo.TypeDesc = nil) or (AStmt.FieldInfo.TypeDesc.Kind <> tyClass)) then
    Unsupported('weak field ' + AStmt.FieldName);
  if IsMethodPtr(AStmt.FieldInfo.TypeDesc) then
  begin
    { a 'procedure of object' field: the place first, then the two words }
    Base := nil;
    if AStmt.IsImplicitSelf then
      Base := AStmt.ImplicitBaseInfo;
    Recv := LowerReceiver(AStmt.RecordName, AStmt.ObjExpr, Base, RecvType,
      GlobalKind(AStmt.IsGlobal, AStmt.IsClassAccess));
    if FRecvRecord or not PlaceHolds(RecvType, AStmt.IsClassAccess) then
      Unsupported('assignment to a method pointer of something that is not a borrowed object');
    { what a call returned is kept until the statement ends }
    if FOwned then
      HoldForStatement(Recv, RecvType);
    AssignMethodPtr(FieldAddr(Recv, AStmt.FieldInfo), AStmt.Expr);
    Exit;
  end;
  if IsRefProc(AStmt.FieldInfo.TypeDesc) and (not AStmt.FieldInfo.IsWeak) and
     (not AStmt.FieldInfo.IsUnretained) then
  begin
    { a closure field.  Upstream takes where the closure assigned is kept,
      then the place, then moves the two words; an object a call returned
      for the place is kept until the statement ends. }
    FClosPre := nil;
    if not ((AStmt.Expr is TFuncCallExpr) or (AStmt.Expr is TMethodCallExpr) or
            (AStmt.Expr is TNilLiteral)) then
    begin
      if AStmt.Expr is TAnonMethodExpr then
        Value := ClosureArgument(AStmt.Expr, 'an assignment')
      else
        Value := ClosurePlace(AStmt.Expr, 'closure assigned from something that is not a variable or a field');
      FClosPre := B.R(B.Copy(mtPtr, Value), mtPtr);
    end;
    Base := nil;
    if AStmt.IsImplicitSelf then
      Base := AStmt.ImplicitBaseInfo;
    Recv := LowerReceiver(AStmt.RecordName, AStmt.ObjExpr, Base, RecvType,
      GlobalKind(AStmt.IsGlobal, AStmt.IsClassAccess));
    if (not FRecvRecord) and not PlaceHolds(RecvType, AStmt.IsClassAccess) then
      Unsupported('assignment to a closure of something that is not a borrowed object');
    if FOwned then
    begin
      { the object first, then the closure a call returns, which goes over
        what the field held; the object is given up when the statement ends }
      if FRecvRecord then
        Unsupported('assignment to a closure of something that is not a borrowed object');
      HoldForStatement(Recv, RecvType);
    end;
    AssignClosure(B.Copy(mtPtr, FieldAddr(Recv, AStmt.FieldInfo)), AStmt.Expr, 2);
    FClosPre := nil;
    Exit;
  end;
  if IsIntf(AStmt.FieldInfo.TypeDesc) and (not AStmt.FieldInfo.IsWeak) and
     (not AStmt.FieldInfo.IsUnretained) then
  begin
    { an interface field: the place first, then its two words }
    Base := nil;
    if AStmt.IsImplicitSelf then
      Base := AStmt.ImplicitBaseInfo;
    Recv := LowerReceiver(AStmt.RecordName, AStmt.ObjExpr, Base, RecvType,
      GlobalKind(AStmt.IsGlobal, AStmt.IsClassAccess));
    if FOwned or ((not FRecvRecord) and not PlaceHolds(RecvType, AStmt.IsClassAccess)) then
      Unsupported('assignment to an interface of something that is not a borrowed object');
    ArrR := B.Copy(mtPtr, FieldAddr(Recv, AStmt.FieldInfo));
    AssignIntf(ArrR, B.Binary(moAdd, mtPtr, B.R(ArrR, mtPtr), B.Imm(8, mtPtr)), AStmt.Expr, True,
      AStmt.FieldInfo.TypeDesc);
    Exit;
  end;
  if IsPlainStaticArray(AStmt.FieldInfo.TypeDesc) and IsPlainStaticArray(AStmt.Expr.ResolvedType) and
     (AStmt.Expr.ResolvedType.RawSize() = AStmt.FieldInfo.TypeDesc.RawSize()) and
     ((AStmt.Expr is TIdentExpr) or (AStmt.Expr is TFieldAccessExpr) or
      IsRecordCall(AStmt.Expr)) then
  begin
    { a whole fixed array given to a field: where the value is, where the
      field is, then its bytes.  One a call returns comes in a block of the
      frame, cleared before the call. }
    if IsRecordCall(AStmt.Expr) then
      Value := LowerExpr(AStmt.Expr)
    else
      Value := ArrayStorage(AStmt.Expr, ArrT);
    Base := nil;
    if AStmt.IsImplicitSelf then
      Base := AStmt.ImplicitBaseInfo;
    Recv := LowerReceiver(AStmt.RecordName, AStmt.ObjExpr, Base, RecvType,
      GlobalKind(AStmt.IsGlobal, AStmt.IsClassAccess));
    if FOwned or ((not FRecvRecord) and not PlaceHolds(RecvType, AStmt.IsClassAccess)) then
      Unsupported('assignment to an array of something that is not a borrowed object');
    B.Call('memcpy', mtVoid, [FieldAddr(Recv, AStmt.FieldInfo), Value,
      B.Imm(AStmt.FieldInfo.TypeDesc.RawSize(), mtI64)]);
    Exit;
  end;
  Value := LowerValueOf(AStmt.Expr, AStmt.FieldInfo.TypeDesc);
  Owned := FOwned;
  Base := nil;
  if AStmt.IsImplicitSelf then
    Base := AStmt.ImplicitBaseInfo;
  Recv := LowerReceiver(AStmt.RecordName, AStmt.ObjExpr, Base, RecvType,
    GlobalKind(AStmt.IsGlobal, AStmt.IsClassAccess));
  if (not FRecvRecord) and not PlaceHolds(RecvType, AStmt.IsClassAccess) then
    Unsupported('assignment to member ' + AStmt.FieldName + ' of a value that is not a class instance or a plain record');
  if FOwned then
    HoldForStatement(Recv, RecvType);
  if AStmt.FieldInfo.IsWeak then
  begin
    WeakStore(FieldAddr(Recv, AStmt.FieldInfo), Value, Owned);
    Exit;
  end;
  StoreAt(FieldAddr(Recv, AStmt.FieldInfo), AStmt.FieldInfo.TypeDesc, Value, Owned,
    AStmt.FieldInfo.IsUnretained, 'field assignment');
end;

{ A weak field holds no reference: the runtime records the place, to clear
  it when the object goes.  A value a call handed over has no other owner
  and is released once recorded, as upstream does. }
procedure TLowerStmt.WeakStore(AAddr, AValue: TMirOperand; AOwned: Boolean);
var
  Keep: TMirOperand;
begin
  if AValue.Typ <> mtPtr then
    Unsupported('weak field given something that is not an object');
  Keep := nil;
  if AOwned then
    Keep := Dup(AValue);
  B.Call('_WeakAssign', mtVoid, [AAddr, AValue]);
  if AOwned then
    B.Call('_ClassRelease', mtVoid, [Keep]);
end;

{ Two words of the frame for an interface a call returns and the statement
  does not use: the next call that returns one writes them. }
function TLowerStmt.IntfDiscardPlace: Int;
var
  Sym: string;
begin
  Sym := 'it.' + IntToStr(B.NewReg());
  B.AddSlot(Sym, 16, 8);
  Result := B.SlotAddr(Sym);
  FIntfDestReg := Result;
end;

{ The reference those two words came to hold is given back. }
procedure TLowerStmt.IntfDiscard(APlace: Int);
begin
  if FIntfDestReg >= 0 then
  begin
    FIntfDestReg := -1;
    Unsupported('interface result of a call of a kind not covered, in a statement');
  end;
  B.Release(akClass, B.R(B.Load(mtPtr, B.R(APlace, mtPtr)), mtPtr));
end;

{ A weak interface field at APlace, given nil or another interface value:
  the runtime stores the object and its table as one (_WeakAssignIntf), in
  a box the place's first word names; the second word is not used.  No
  reference to the object is taken or given back.  As upstream. }
procedure TLowerStmt.WeakIntfStore(APlace: Int; AExpr: TASTExpr);
var
  SObj, STab, O, T: Int;
  Held: Boolean;
begin
  if AExpr is TNilLiteral then
  begin
    B.Call('_WeakAssignIntf', mtVoid, [B.R(APlace, mtPtr), B.Imm(0, mtPtr), B.Imm(0, mtPtr)]);
    Exit;
  end;
  if (not IsIntf(AExpr.ResolvedType)) or IsIntfCall(AExpr) then
    Unsupported('weak interface field given something that is not an interface variable');
  IntfWords(AExpr, '', False, nil, 'weak interface field given something', SObj, STab, Held);
  O := B.Load(mtPtr, B.R(SObj, mtPtr));
  T := B.Load(mtPtr, B.R(STab, mtPtr));
  B.Call('_WeakAssignIntf', mtVoid, [B.R(APlace, mtPtr), B.R(O, mtPtr), B.R(T, mtPtr)]);
end;

{ A value given to an interface's two words, the object's at AObj and the
  table's at ATab, wherever they are kept: a variable of this routine, a
  field, a module-level variable.
    nil: what the place held gives its reference back, and both clear.
    a call that returns an interface: it writes two words of the frame,
      which it finds clear and fills with a reference of the caller's; the
      place gives up what it held and takes them.  The frame does not own
      them meanwhile: a call that raises leaves them as upstream's does.
    another interface value: its object gets a reference, what the place
      held gives its own back, then the two words are copied.
    an object: the first word takes it as a variable of the object's class
      would, the second the table of the methods that class answers the
      interface with. }
procedure TLowerStmt.AssignIntf(AObj, ATab: Int; AExpr: TASTExpr; ACallOk: Boolean;
  AIntf: TTypeDesc);
var
  Sym: string;
  Mark, SObj, STab, O, T: Int;
  Value: TMirOperand;
  Owned, Held: Boolean;
begin
  if AExpr is TNilLiteral then
  begin
    O := B.Load(mtPtr, B.R(AObj, mtPtr));
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(ATab, mtPtr));
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(AObj, mtPtr));
    B.Release(akClass, B.R(O, mtPtr));
    Exit;
  end;
  if IsIntfCall(AExpr) then
  begin
    if not ACallOk then
      Unsupported('interface result given the result of a call');
    Sym := 'it.' + IntToStr(B.NewReg());
    B.AddSlot(Sym, 16, 8);
    Mark := B.SlotAddr(Sym);
    FIntfDestReg := Mark;
    Value := LowerExpr(AExpr);
    if (FIntfDestReg >= 0) or (not Value.IsReg) or (Value.Reg <> Mark) then
    begin
      FIntfDestReg := -1;
      Unsupported('interface variable given a call of a kind not covered');
    end;
    B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(Mark, mtPtr),
      B.Imm(8, mtPtr)), mtPtr)), mtPtr), B.R(ATab, mtPtr));
    O := B.Load(mtPtr, B.R(AObj, mtPtr));
    B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(Mark, mtPtr)), mtPtr), B.R(AObj, mtPtr));
    B.Release(akClass, B.R(O, mtPtr));
    Exit;
  end;
  if IsIntf(AExpr.ResolvedType) then
  begin
    { a weak field's two words are read as any field's, and the reference
      the destination takes is its own }
    FWeakIntfOk := True;
    try
      IntfWords(AExpr, '', False, nil, 'interface given something', SObj, STab, Held);
    finally
      FWeakIntfOk := False;
    end;
    T := B.Load(mtPtr, B.R(STab, mtPtr));
    O := B.Load(mtPtr, B.R(SObj, mtPtr));
    B.Retain(akClass, B.R(O, mtPtr));
    B.Store(mtPtr, B.R(T, mtPtr), B.R(ATab, mtPtr));
    Mark := B.Load(mtPtr, B.R(AObj, mtPtr));
    B.Store(mtPtr, B.R(O, mtPtr), B.R(AObj, mtPtr));
    B.Release(akClass, B.R(Mark, mtPtr));
    Exit;
  end;
  if (AExpr.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> tyClass) then
    Unsupported('interface variable given something that is not an object');
  Sym := '';
  if FEnv <> nil then
    Sym := FEnv.ItabFor(AExpr.ResolvedType, AIntf, FFunc.Name);
  if Sym = '' then
    Unsupported('interface variable whose table of methods is not certain');
  Value := LowerExpr(AExpr);
  Owned := FOwned;
  { the table first, then the object, what the place held released last }
  if Value.IsReg and not Owned then
    B.Retain(akClass, Dup(Value));
  B.Store(mtPtr, B.R(B.SymAddr(Sym), mtPtr), B.R(ATab, mtPtr));
  StoreAt(B.R(AObj, mtPtr), AExpr.ResolvedType, Value, True, False,
    'assignment to an interface variable');
end;

procedure TLowerStmt.LowerAssignment(AStmt: TAssignment);
var
  V: TLocal;
  Value: TMirOperand;
  Field: TFieldInfo;
  ArrT: TTypeDesc;
  Owned: Boolean;
  Tail: TASTExpr;
  Mark: Int;
  Sym: string;
begin
  if AStmt.SetterCall <> nil then
  begin
    { the setter's call is this statement, not another line of the source }
    FQuietLine := True;
    LowerStmt(AStmt.SetterCall);
    Exit;
  end;
  if AStmt.IsWeakLhs then
  begin
    { a [Weak] object variable of this routine, in the frame or shared with
      a closure: the runtime writes the word and notes where it is; no
      reference is taken, and one a call handed over is given back after.
      As upstream has it. }
    V := nil;
    if AStmt.ImplicitSelfField = nil then
      V := FindVar(AStmt.Name);
    if (V = nil) or (not V.Weak) or (not V.ByRef) then
      Unsupported('assignment to a weak variable');
    Mark := FHeld.Count;
    Value := LowerExpr(AStmt.Expr);
    Owned := FOwned;
    FOwned := False;
    B.Call('_WeakAssign', mtVoid, [B.R(V.Reg, mtPtr), Value]);
    if Owned and Value.IsReg then
      B.Release(akClass, Dup(Value));
    DropTemps(Mark);
    Exit;
  end;
  if AStmt.ImplicitSelfField <> nil then
  begin
    { a bare field name inside a method }
    Field := TFieldInfo(AStmt.ImplicitSelfField);
    if IsMethodPtr(Field.TypeDesc) then
    begin
      AssignMethodPtr(FieldAddr(SelfValue(), Field), AStmt.Expr);
      Exit;
    end;
    if IsRefProc(Field.TypeDesc) then
    begin
      if Field.IsWeak or Field.IsUnretained then
        Unsupported('weak field ' + Field.Name);
      AssignClosure(B.Copy(mtPtr, FieldAddr(SelfValue(), Field)), AStmt.Expr, 1);
      Exit;
    end;
    if IsIntf(Field.TypeDesc) then
    begin
      if Field.IsUnretained then
        Unsupported('weak field ' + Field.Name);
      if Field.IsWeak then
      begin
        WeakIntfStore(B.Copy(mtPtr, FieldAddr(SelfValue(), Field)), AStmt.Expr);
        Exit;
      end;
      Mark := B.Copy(mtPtr, FieldAddr(SelfValue(), Field));
      AssignIntf(Mark, B.Binary(moAdd, mtPtr, B.R(Mark, mtPtr), B.Imm(8, mtPtr)), AStmt.Expr, True,
        Field.TypeDesc);
      Exit;
    end;
    if Field.IsWeak then
    begin
      if (Field.TypeDesc = nil) or (Field.TypeDesc.Kind <> tyClass) then
        Unsupported('weak field ' + Field.Name);
      Value := LowerExpr(AStmt.Expr);
      Owned := FOwned;
      WeakStore(FieldAddr(SelfValue(), Field), Value, Owned);
      Exit;
    end;
    if IsRecordCall(AStmt.Expr) and (Field.TypeDesc <> nil) and (Field.TypeDesc.Kind = tyRecord) and
       not IsPlainRecord(Field.TypeDesc) then
    begin
      CallViaTemp(FieldAddr(SelfValue(), Field), Field.TypeDesc, AStmt.Expr);
      Exit;
    end;
    if IsIntfRecordCall(AStmt.Expr) and (Field.TypeDesc <> nil) and (Field.TypeDesc.Kind = tyRecord) then
    begin
      { through an interface the call writes the field itself: its place
        first, as upstream has it }
      CallInto(B.R(B.Copy(mtPtr, FieldAddr(SelfValue(), Field)), mtPtr), AStmt.Expr);
      Exit;
    end;
    if IsPlainStaticArray(Field.TypeDesc) and IsPlainStaticArray(AStmt.Expr.ResolvedType) and
       (AStmt.Expr.ResolvedType.RawSize() = Field.TypeDesc.RawSize()) and
       ((AStmt.Expr is TIdentExpr) or (AStmt.Expr is TFieldAccessExpr) or
        IsRecordCall(AStmt.Expr)) then
    begin
      { a whole fixed array: its bytes }
      if IsRecordCall(AStmt.Expr) then
        Value := LowerExpr(AStmt.Expr)
      else
        Value := ArrayStorage(AStmt.Expr, ArrT);
      B.Call('memcpy', mtVoid, [FieldAddr(SelfValue(), Field), Value,
        B.Imm(Field.TypeDesc.RawSize(), mtI64)]);
      Exit;
    end;
    Value := LowerValueOf(AStmt.Expr, Field.TypeDesc);
    Owned := FOwned;
    StoreAt(FieldAddr(SelfValue(), Field), Field.TypeDesc, Value, Owned,
      Field.IsUnretained, 'field assignment');
    Exit;
  end;
  { a thread variable that is a record is reached as a module-level one is,
    at its place in the running thread }
  if AStmt.IsGlobal and
     ((not AStmt.IsThreadVar) or
      ((AStmt.ResolvedLhsType <> nil) and (AStmt.ResolvedLhsType.Kind = tyRecord))) and
     (AStmt.QualifierUnit = '') and
     (not AStmt.IsUnretainedLhs) and (AStmt.ResolvedLhsType <> nil) then
  begin
    if IsRefProc(AStmt.ResolvedLhsType) then
    begin
      { a module-level closure: its two words }
      AssignClosure(B.Copy(mtPtr, GlobalAddr(AStmt.Name)), AStmt.Expr, 0);
      Exit;
    end;
    if IsIntf(AStmt.ResolvedLhsType) then
    begin
      { a module-level interface: a label for each of its two words }
      Mark := B.Copy(mtPtr, GlobalAddr(AStmt.Name + '_obj'));
      AssignIntf(Mark, B.Copy(mtPtr, GlobalAddr(AStmt.Name + '_itab')), AStmt.Expr, True,
        AStmt.ResolvedLhsType);
      Exit;
    end;
    if IsRecordCall(AStmt.Expr) and not CallAliasesDest(AStmt.Expr, AStmt.Name, True) then
    begin
      CallInto(GlobalAddr(AStmt.Name), AStmt.Expr);
      Exit;
    end;
    if IsIntfRecordCall(AStmt.Expr) and (AStmt.ResolvedLhsType.Kind = tyRecord) then
    begin
      { through an interface the call always writes the variable itself }
      CallInto(GlobalAddr(AStmt.Name), AStmt.Expr);
      Exit;
    end;
    if IsRecordCall(AStmt.Expr) and (AStmt.ResolvedLhsType.Kind = tyRecord) and
       not IsPlainRecord(AStmt.ResolvedLhsType) then
    begin
      CallViaTemp(GlobalAddr(AStmt.Name), AStmt.ResolvedLhsType, AStmt.Expr);
      Exit;
    end;
    if IsPlainStaticArray(AStmt.ResolvedLhsType) and (not IsRecordCall(AStmt.Expr)) and
       IsPlainStaticArray(AStmt.Expr.ResolvedType) and
       (AStmt.Expr.ResolvedType.RawSize() = AStmt.ResolvedLhsType.RawSize()) then
    begin
      { a whole fixed array: its bytes }
      Value := ArrayStorage(AStmt.Expr, ArrT);
      B.Call('memcpy', mtVoid, [GlobalAddr(AStmt.Name), Value,
        B.Imm(AStmt.ResolvedLhsType.RawSize(), mtI64)]);
      Exit;
    end;
    { the value first, then the store, with a field's rules }
    Value := LowerValueOf(AStmt.Expr, AStmt.ResolvedLhsType);
    Owned := FOwned;
    StoreAt(GlobalAddr(AStmt.Name), AStmt.ResolvedLhsType, Value, Owned, False,
      'assignment to a global variable');
    Exit;
  end;
  if AStmt.IsGlobal and AStmt.IsThreadVar and (AStmt.QualifierUnit = '') and
     (not AStmt.IsUnretainedLhs) and (AStmt.ResolvedLhsType <> nil) and
     ((KindOf(AStmt.ResolvedLhsType) <> vkNone) or IsIntf(AStmt.ResolvedLhsType) or
      IsRefProc(AStmt.ResolvedLhsType)) then
  begin
    if IsRefProc(AStmt.ResolvedLhsType) then
    begin
      { a thread's closure: its two words }
      AssignClosure(B.Copy(mtPtr, ThreadAddr(AStmt.Name)), AStmt.Expr, 0);
      Exit;
    end;
    if IsIntf(AStmt.ResolvedLhsType) then
    begin
      { a thread's interface: a label for each of its two words }
      Mark := B.Copy(mtPtr, ThreadAddr(AStmt.Name + '_obj'));
      AssignIntf(Mark, B.Copy(mtPtr, ThreadAddr(AStmt.Name + '_itab')), AStmt.Expr, True,
        AStmt.ResolvedLhsType);
      Exit;
    end;
    { a thread variable: the value, then the store, with a field's rules }
    Value := LowerValueOf(AStmt.Expr, AStmt.ResolvedLhsType);
    Owned := FOwned;
    StoreAt(ThreadAddr(AStmt.Name), AStmt.ResolvedLhsType, Value, Owned, False,
      'assignment to a thread variable');
    Exit;
  end;
  V := FindVar(AStmt.Name);
  if (V = nil) or AStmt.IsGlobal or AStmt.IsThreadVar or (AStmt.QualifierUnit <> '') then
    Unsupported('assignment to ' + AStmt.Name + ', which is not a local');
  if AStmt.IsUnretainedLhs then
    Unsupported('assignment to an unretained variable');
  if IsRefProc(V.Desc) and V.ByRef and ((V.Fields <> '') or V.RefParam) and
     ((AStmt.Expr is TNilLiteral) or (AStmt.Expr is TAnonMethodExpr) or
      (AStmt.Expr is TIdentExpr) or (AStmt.Expr is TFieldAccessExpr) or
      (AStmt.Expr is TDerefExpr) or
      (AStmt.Expr is TFuncCallExpr) or (AStmt.Expr is TMethodCallExpr)) then
  begin
    { a closure variable of the routine: its two words }
    AssignClosure(V.Reg, AStmt.Expr, 0);
    Exit;
  end;
  if V.Weak then
    Unsupported('assignment to a weak variable');
  if IsMethodPtr(V.Desc) then
  begin
    if V.ByRef or (V.Slot <> '') then
      Unsupported('assignment to a method pointer that is not a variable of this routine');
    AssignMethodPtr(B.R(V.Reg, mtPtr), AStmt.Expr);
    Exit;
  end;
  if IsIntf(V.Desc) then
  begin
    if not V.ByRef then
      Unsupported('assignment to an interface that is not a variable of this routine');
    { Result too: the call fills two words of the frame, then what the
      caller's place held is given up and it takes them, as upstream has it }
    AssignIntf(V.Reg, B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), AStmt.Expr,
      True, V.Desc);
    Exit;
  end;
  Tail := InPlaceAppendTail(AStmt, FAppendReach);
  if (Tail <> nil) and (V.Slot <> '') and (not V.ByRef) and (V.Desc <> nil) and
     (V.Desc.Kind = tyString) and (Copy(V.Slot, 0, 2) <> 'p.') then
  begin
    { S := S + X on a string only its slot reaches: the runtime grows S in
      place when the slot holds the only reference, as upstream has it do.
      Concatenating instead copies the whole string at every step. }
    Mark := FHeld.Count;
    Value := StringOperand(Tail);
    B.Call('_StringAppend', mtVoid, [B.R(B.SlotAddr(V.Slot), mtPtr), Value]);
    DropTemps(Mark);
    Exit;
  end;
  if IsRecordCall(AStmt.Expr) and V.ByRef and (V.Slot = '') and (V.Desc <> nil) and
     ((V.Desc.Kind = tyRecord) or IsPlainStaticArray(V.Desc)) and (not V.IsConst) and
     not CallAliasesDest(AStmt.Expr, AStmt.Name, False) then
  begin
    CallInto(B.R(V.Reg, mtPtr), AStmt.Expr);
    Exit;
  end;
  if IsIntfRecordCall(AStmt.Expr) and V.ByRef and (V.Slot = '') and (V.Desc <> nil) and
     (V.Desc.Kind = tyRecord) and (not V.IsConst) then
  begin
    { through an interface the call always writes the variable itself:
      what it held is given up before the arguments are evaluated, and an
      argument that reads it finds it so.  As upstream. }
    CallInto(B.R(V.Reg, mtPtr), AStmt.Expr);
    Exit;
  end;
  if IsPlainStaticArray(V.Desc) and V.ByRef and (V.Slot = '') and (not V.IsConst) and
     (not IsRecordCall(AStmt.Expr)) and IsPlainStaticArray(AStmt.Expr.ResolvedType) and
     (AStmt.Expr.ResolvedType.RawSize() = V.Desc.RawSize()) then
  begin
    { a whole fixed array: its bytes }
    Value := ArrayStorage(AStmt.Expr, ArrT);
    B.Call('memcpy', mtVoid, [B.R(V.Reg, mtPtr), Value, B.Imm(V.Desc.RawSize(), mtI64)]);
    Exit;
  end;
  if IsRecordCall(AStmt.Expr) and V.ByRef and (V.Slot = '') and (V.Desc <> nil) and
     (V.Desc.Kind = tyRecord) and (not V.IsConst) and not IsPlainRecord(V.Desc) then
  begin
    CallViaTemp(B.R(V.Reg, mtPtr), V.Desc, AStmt.Expr);
    Exit;
  end;
  Value := LowerValueOf(AStmt.Expr, V.Desc);
  WriteVar(V, Value, FOwned, 'assignment');
end;

{ Place := Call(...) for a record with counted fields when the call may
  read the place, or the place is a field: the call fills a block of the
  frame, cleared, whose references the frame owns while it holds them; then
  the place gives up what it held and takes the block's bytes, references
  included, and the block is cleared again. }
procedure TLowerStmt.CallViaTemp(AAddr: TMirOperand; AType: TTypeDesc; ACall: TASTExpr);
var
  Value: TMirOperand;
  Slot, Fields: string;
  T: Int;
begin
  if not AAddr.IsReg then
    Unsupported('record assigned from a call at a constant address');
  Fields := RecordFields(AType);
  Inc(FRecTemps);
  Slot := 'rt' + IntToStr(FRecTemps);
  B.AddRecordSlot(Slot, ((AType.RawSize() + 7) div 8) * 8, Fields, FFrontSlots);
  Inc(FFrontSlots);
  { a call that raises leaves what it had put in the block: the try that
    catches it in this routine gives it up (upstream releases its scratch
    on the unwind) }
  FRecLog.Add(Slot + '|' + IntToStr(((AType.RawSize() + 7) div 8) * 8) + '|' + Fields);
  T := B.SlotAddr(Slot);
  FRecDestReg := T;
  Value := LowerExpr(ACall);
  if (FRecDestReg >= 0) or (not Value.IsReg) or (Value.Reg <> T) then
    Unsupported('record assigned from a call that is not a plain call');
  { the place takes the block's bytes, the block is cleared, and only then
    is what the place held released: code a release runs finds the new
    value there, and the frame no longer owns what the place now does }
  ParkFields(Fields, AAddr.Reg);
  B.Call('memcpy', mtVoid, [AAddr, B.R(T, mtPtr), B.Imm(AType.RawSize(), mtI64)]);
  B.Call('memset', mtVoid, [B.R(T, mtPtr), B.Imm(0, mtI64), B.Imm(AType.RawSize(), mtI64)]);
  ReleaseParked(Fields);
end;

{ A call to a routine of the program whose result is a record. }
function TLowerStmt.IsRecordCall(AExpr: TASTExpr): Boolean;
begin
  Result := (AExpr.ResolvedType <> nil) and
    ((AExpr.ResolvedType.Kind = tyRecord) or IsPlainStaticArray(AExpr.ResolvedType)) and
    (((AExpr is TFuncCallExpr) and (TFuncCallExpr(AExpr).ResolvedDecl <> nil) and
      (not TFuncCallExpr(AExpr).IsTypeCast)) or
     ((AExpr is TMethodCallExpr) and (TMethodCallExpr(AExpr).ResolvedMethod <> nil)));
end;

{ Upstream's own test (CallAliasesDestVar) for a call that may read the
  variable it is assigned to: any argument that is not a literal or another
  variable's bare name.  Such a call writes a block of the frame, copied to
  the variable afterwards; the names are compared as written, as upstream
  compares them. }
function TLowerStmt.CallAliasesDest(AExpr: TASTExpr; const AName: string;
  AIsGlobal: Boolean): Boolean;
var
  Args: TObjectList;
  I: Int;
  Arg: TASTExpr;
begin
  Result := False;
  Args := nil;
  if AExpr is TFuncCallExpr then
    Args := TFuncCallExpr(AExpr).Args
  else if AExpr is TMethodCallExpr then
    Args := TMethodCallExpr(AExpr).Args;
  if Args = nil then
    Exit;
  for I := 0 to Args.Count - 1 do
  begin
    Arg := TASTExpr(Args.Items[I]);
    if (Arg is TIntLiteral) or (Arg is TFloatLiteral) or (Arg is TStringLiteral) or
       (Arg is TNilLiteral) then
      Continue;
    if Arg is TIdentExpr then
    begin
      if TIdentExpr(Arg).Name <> AName then Continue;
      if TIdentExpr(Arg).IsGlobal <> AIsGlobal then Continue;
      Exit(True);
    end;
    Exit(True);
  end;
end;

{ Variable := Call(...) for a record with nothing counted: the call writes
  the variable itself, as upstream's does, not a copy made afterwards.  The
  routine is left to upstream when it was not that call that took the
  variable's address.  A record with counted fields always comes through a
  block of the frame, so that what the variable held is released once the
  new value is in (upstream, since f2f1ffc4). }
procedure TLowerStmt.CallInto(AAddr: TMirOperand; ACall: TASTExpr);
var
  Value: TMirOperand;
begin
  if (ACall.ResolvedType <> nil) and (ACall.ResolvedType.Kind = tyRecord) and
     not IsPlainRecord(ACall.ResolvedType) then
  begin
    CallViaTemp(AAddr, ACall.ResolvedType, ACall);
    Exit;
  end;
  FRecDestReg := AAddr.Reg;
  Value := LowerExpr(ACall);
  if (FRecDestReg >= 0) or (not Value.IsReg) or (Value.Reg <> AAddr.Reg) then
    Unsupported('record assigned from a call that is not a plain call');
end;

{ Arr[I] := V for an array that is a field.  Upstream's order differs by
  kind and is kept: for a dynamic array the index, a first check, the value,
  then the array read again and checked again (the value may have replaced
  it); for a static array the value, then the index and its check. }
procedure TLowerStmt.StoreElement(AField: TFieldAssignment; ASub: TStaticSubscriptAssign);
var
  Arr: TTypeDesc;
  Idx, Value, Addr: TMirOperand;
  Owned: Boolean;
  IndexExpr, ValueExpr: TASTExpr;
  Local: TLocal;
  GlobalName: string;
  HeldSlot: string;
  HeldType: TTypeDesc;
  Uniq: Int;
  LFail, LOk, LChk: string;
  RecvOnce: Boolean;
  RecvReg: Int;
  Pinned: Int;
  Parked: string;

  function Storage(): TMirOperand;
  var
    Recv: TMirOperand;
    RecvType: TTypeDesc;
    Base: TFieldInfo;
  begin
    if RecvReg >= 0 then
      Exit(FieldAddr(B.R(RecvReg, mtPtr), AField.FieldInfo));
    if HeldSlot <> '' then
      Exit(B.R(B.SlotAddr(HeldSlot), mtPtr));
    if Local <> nil then
      Exit(AddrOf(Local));
    if GlobalName <> '' then
      Exit(GlobalAddr(GlobalName));
    if ASub <> nil then
      Exit(FieldAddr(SelfValue(), ASub.ImplicitFieldInfo));
    Base := nil;
    if AField.IsImplicitSelf then
      Base := AField.ImplicitBaseInfo;
    Recv := LowerReceiver(AField.RecordName, AField.ObjExpr, Base, RecvType,
      GlobalKind(AField.IsGlobal, AField.IsClassAccess));
    if (not FRecvRecord) and not PlaceHolds(RecvType, AField.IsClassAccess) then
      Unsupported('element of an array field of a value that is not an object or a record');
    if RecvOnce then
    begin
      { the object a call gave: asked for once, kept to the statement's end
        when the call handed over a reference, and the array read from it
        again each time, as upstream has it }
      if Recv.Typ <> mtPtr then
        Unsupported('element of an array field of a value that is not an object');
      if FOwned then
        HoldForStatement(Recv, RecvType);
      FOwned := False;
      RecvReg := B.Copy(mtPtr, Recv);
      Exit(FieldAddr(B.R(RecvReg, mtPtr), AField.FieldInfo));
    end;
    if FOwned then
      Unsupported('element of an array field of a call''s result');
    Result := FieldAddr(Recv, AField.FieldInfo);
  end;

  { A character of a string: the index, the byte, then the string made its
    holder's alone (the runtime copies one that is shared), put back in its
    place, checked and written.  AKind: 0 a variable of the routine, 1 a
    field the statement names as the string, 2 the field of the assignment. }
  procedure StringCharWrite(AIndex, AValue: TASTExpr; AKind: Int);
  var
    Idx, Value, Addr: TMirOperand;
    Uniq: Int;
    LFail, LOk, LChk: string;
    FInfo: TFieldInfo;
  begin
  Idx := LowerInt(AIndex, 'string index');
  if (AValue is TFuncCallExpr) and
     IsBuiltinCall(TFuncCallExpr(AValue), 'Chr') and
     (TFuncCallExpr(AValue).Args.Count = 1) then
    Value := LowerInt(TASTExpr(TFuncCallExpr(AValue).Args.Items[0]),
      'byte stored in a string')
  else if (AValue is TStringLiteral) and
          (Length(TStringLiteral(AValue).Value) = 1) then
    Value := B.Imm(Ord(TStringLiteral(AValue).Value[0]), mtI64)
  else
    Value := LowerInt(AValue, 'byte stored in a string');
  if Value.IsReg then
    Value := B.R(B.Convert(moTrunc, mtI8, Value), mtI8)
  else
    Value := B.Imm(WrapConst(Value.Value, 1, False), mtI8);
  if AKind = 0 then
    Addr := AddrOf(Local)
  else if AKind = 1 then
    Addr := B.R(B.Copy(mtPtr, FieldPlace(ASub.BaseExpr, 'character written to a string', FInfo)), mtPtr)
  else
    Addr := B.R(B.Copy(mtPtr, Storage()), mtPtr);
  Uniq := B.Call('_StringUnique', mtPtr, [B.R(B.Load(mtPtr, Addr), mtPtr)]);
  B.Store(mtPtr, B.R(Uniq, mtPtr), Dup(Addr));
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
  B.Store(mtI8, Value, B.R(B.Binary(moAdd, mtPtr, B.R(Uniq, mtPtr),
    B.R(B.Convert(moBitcast, mtPtr, Dup(Idx)), mtPtr)), mtPtr));
  end;

begin
  Local := nil;
  GlobalName := '';
  HeldSlot := '';
  Parked := '';
  RecvOnce := False;
  RecvReg := -1;
  if (ASub <> nil) and (ASub.BaseExpr <> nil) and (ASub.BaseExpr.ResolvedType <> nil) and
     (ASub.BaseExpr.ResolvedType.Kind = tyString) and IsFieldPlace(ASub.BaseExpr) and
     (ASub.PropWriteInfo = nil) and (ASub.SetterCall = nil) then
  begin
    StringCharWrite(ASub.IndexExpr, ASub.ValueExpr, 1);
    Exit;
  end;
  if (ASub = nil) and (AField <> nil) and (AField.FieldInfo <> nil) and
     (AField.FieldInfo.TypeDesc <> nil) and (AField.FieldInfo.TypeDesc.Kind = tyString) and
     (AField.PropIndexExpr <> nil) and (not AField.IsClassVarWrite) and
     (not AField.FieldInfo.IsWeak) and (not AField.FieldInfo.IsUnretained) and
     not ((AField.ObjExpr <> nil) and ExprMayCall(AField.ObjExpr)) and
     not (AField.IsGlobal and (AField.IsImplicitSelf or (AField.ObjExpr <> nil))) then
  begin
    StringCharWrite(AField.PropIndexExpr, AField.Expr, 2);
    Exit;
  end;
  if (ASub <> nil) and (not ASub.IsImplicitSelf) and (ASub.BaseExpr = nil) and
     (not ASub.IsGlobal) and (ASub.PropWriteInfo = nil) and (ASub.SetterCall = nil) then
  begin
    { a local dynamic array, or one that came by reference }
    Local := FindVar(ASub.ArrayName);
    if (Local <> nil) and Local.IsOpen then
    begin
      { an element of an open array, which is the caller's: the index and
        its check, the value, then the store, as upstream has them }
      if (ASub.IndexExpr = nil) or (not IsIndexCheck(ASub.IndexExpr)) or
         (not QuietIndex(ASub.IndexExpr)) then
        Unsupported('element write to an open array without its check');
      Arr := ElemTypeOf(Local.Desc);
      Idx := LowerInt(ASub.IndexExpr, 'array index');
      Value := LowerValueOf(ASub.ValueExpr, Arr);
      Owned := FOwned;
      Addr := B.R(B.Binary(moAdd, mtPtr, B.R(Local.Reg, mtPtr), B.R(B.Convert(moBitcast, mtPtr,
        B.R(B.Binary(moMul, mtI64, Dup(Idx), B.Imm(Arr.RawSize(), mtI64)), mtI64)), mtPtr)), mtPtr);
      StoreAt(Addr, Arr, Value, Owned, False, 'array element');
      Exit;
    end;
    if (Local <> nil) and (Local.Desc <> nil) and (Local.Desc.Kind = tyPChar) then
    begin
      { a byte through a raw pointer: the index, the byte, then the pointer }
      Idx := LowerInt(ASub.IndexExpr, 'PChar index');
      { Chr(N) and a one-character literal are the byte itself here, as
        upstream stores them: no string is made }
      if (ASub.ValueExpr is TFuncCallExpr) and
         IsBuiltinCall(TFuncCallExpr(ASub.ValueExpr), 'Chr') and
         (TFuncCallExpr(ASub.ValueExpr).Args.Count = 1) then
        Value := LowerInt(TASTExpr(TFuncCallExpr(ASub.ValueExpr).Args.Items[0]),
          'byte stored through a PChar')
      else if (ASub.ValueExpr is TStringLiteral) and
              (Length(TStringLiteral(ASub.ValueExpr).Value) = 1) then
        Value := B.Imm(Ord(TStringLiteral(ASub.ValueExpr).Value[0]), mtI64)
      else
        Value := LowerInt(ASub.ValueExpr, 'byte stored through a PChar');
      if Value.IsReg then
        Value := B.R(B.Convert(moTrunc, mtI8, Value), mtI8)
      else
        Value := B.Imm(WrapConst(Value.Value, 1, False), mtI8);
      Addr := B.R(B.Binary(moAdd, mtPtr, ReadVar(Local),
        B.R(B.Convert(moBitcast, mtPtr, Idx), mtPtr)), mtPtr);
      B.Store(mtI8, Value, Addr);
      Exit;
    end;
    if (Local <> nil) and (Local.Desc <> nil) and (Local.Desc.Kind = tyString) and
       ((Local.Slot <> '') or Local.ByRef) and (not Local.IsConst) and (not Local.IsOpen) then
    begin
      { a character of a string variable: the index, the byte, then the
        string made this variable's alone (the runtime copies one that is
        shared), put back in its place, checked and written }
      StringCharWrite(ASub.IndexExpr, ASub.ValueExpr, 0);
      Exit;
    end;
    if (Local = nil) or (Local.Desc = nil) or
       not ((Local.Desc.Kind = tyDynArray) or
            (IsPlainStaticArray(Local.Desc) and Local.ByRef and (Local.Slot = '')) or
            ((CountedArrayFields(Local.Desc) <> '') and (Local.Fields <> '') and Local.ByRef and
             (Local.Slot = ''))) or
       ((Local.Slot = '') and not Local.ByRef) then
      Unsupported('element write to an array that is not a field or a local array');
    Arr := Local.Desc;
    IndexExpr := ASub.IndexExpr;
    ValueExpr := ASub.ValueExpr;
  end
  else if (ASub <> nil) and ASub.IsGlobal and (not ASub.IsImplicitSelf) and
          (ASub.BaseExpr = nil) and (not ASub.IsVarParam) and (ASub.PropWriteInfo = nil) and
          (ASub.SetterCall = nil) and (FindVar(ASub.ArrayName) = nil) and
          (ASub.ResolvedArrayType <> nil) then
  begin
    { a module-level array: its place at a fixed address }
    GlobalName := ASub.ArrayName;
    Arr := ASub.ResolvedArrayType;
    IndexExpr := ASub.IndexExpr;
    ValueExpr := ASub.ValueExpr;
  end
  else if (ASub <> nil) and (ASub.BaseExpr <> nil) and (ASub.BaseExpr.ResolvedType <> nil) and
          (ASub.BaseExpr.ResolvedType.Kind = tyDynArray) and
          (ASub.BaseExpr is TStringSubscriptExpr) and (ASub.PropWriteInfo = nil) and
          (ASub.SetterCall = nil) and (ElemTypeOf(ASub.BaseExpr.ResolvedType) <> nil) then
  begin
    { a dynamic array that is an element of another array: upstream reads
      it once, before the index and the value, and writes through what it
      read; kept in a word of the frame for the two checks }
    Arr := ASub.BaseExpr.ResolvedType;
    IndexExpr := ASub.IndexExpr;
    ValueExpr := ASub.ValueExpr;
    Addr := ArrayStorage(ASub.BaseExpr, HeldType);
    Pinned := B.Load(mtPtr, Addr);
    if ExprMayCall(ValueExpr) or ExprMayCall(IndexExpr) then
    begin
      { the index or the value could free the inner array: upstream keeps
        it alive to the statement's end }
      B.Retain(ArcKindOf(Arr), B.R(Pinned, mtPtr));
      HoldForStatement(B.R(Pinned, mtPtr), Arr);
    end;
    Inc(FFormats);
    HeldSlot := 'arr' + IntToStr(FFormats);
    B.AddSlot(HeldSlot, 8, 8);
    B.Store(mtPtr, B.R(Pinned, mtPtr), B.R(B.SlotAddr(HeldSlot), mtPtr));
  end
  else if (ASub <> nil) and (ASub.BaseExpr is TStringSubscriptExpr) and
          IsPlainStaticArray(ASub.BaseExpr.ResolvedType) and (ASub.BaseExpr.ResolvedType.Kind = tyStaticArray) and
          (ASub.PropWriteInfo = nil) and (ASub.SetterCall = nil) and (ASub.IndexExpr <> nil) and
          IsFieldPlace(TStringSubscriptExpr(ASub.BaseExpr).StrExpr) then
  begin
    { a fixed array that is an element of a fixed array in a field: where
      the inner one is (the outer index and its check), the value, then
      the inner index and its check.  Upstream's order. }
    Arr := ASub.BaseExpr.ResolvedType;
    if ExprMayCall(ASub.ValueExpr) then
    begin
      { a value that may run code: the inner index first, with its check,
        and kept; the value; then the inner array is found, with the outer
        index read now and checked.  If that check raises, the reference the
        value came with is given back: it waits where the unwinder looks. }
      if not (ASub.IndexExpr is TIntLiteral) then
      begin
        Idx := LowerInt(ASub.IndexExpr, 'array index');
        if Idx.IsReg then
          Idx := B.R(B.Copy(mtI64, Idx), mtI64);
      end;
      Value := LowerValueOf(ASub.ValueExpr, ElemTypeOf(Arr));
      Owned := FOwned;
      if Owned and Value.IsReg and (Value.Typ = mtPtr) and IsManaged(ElemTypeOf(Arr)) and
         (ElemTypeOf(Arr).Kind in [tyString, tyClass, tyDynArray]) then
        Parked := NewTempKind(Value, ArcKindOf(ElemTypeOf(Arr)));
      if ASub.IndexExpr is TIntLiteral then
        Idx := LowerInt(ASub.IndexExpr, 'array index');
      RecvReg := B.Copy(mtPtr, ArrayStorage(ASub.BaseExpr, HeldType));
      if Parked <> '' then
      begin
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(B.SlotAddr(Parked), mtPtr));
        GiveBack(Parked, ArcKindOf(ElemTypeOf(Arr)));
      end;
    end
    else
    begin
      RecvReg := B.Copy(mtPtr, ArrayStorage(ASub.BaseExpr, HeldType));
      Value := LowerValueOf(ASub.ValueExpr, ElemTypeOf(Arr));
      Owned := FOwned;
      Idx := LowerInt(ASub.IndexExpr, 'array index');
    end;
    StoreAt(ElemAddr(B.R(RecvReg, mtPtr), Arr, Idx), ElemTypeOf(Arr), Value, Owned, False,
      'array element');
    Exit;
  end
  else if (ASub <> nil) and (ASub.BaseExpr is TIdentExpr) and TIdentExpr(ASub.BaseExpr).IsGlobal and
          (TIdentExpr(ASub.BaseExpr).QualifierUnit <> '') and (not TIdentExpr(ASub.BaseExpr).IsThreadVar) and
          (not TIdentExpr(ASub.BaseExpr).IsConstant) and (TIdentExpr(ASub.BaseExpr).ConstArraySymbol = '') and
          (FindVar(TIdentExpr(ASub.BaseExpr).Name) = nil) and (ASub.PropWriteInfo = nil) and
          (ASub.SetterCall = nil) and (ASub.BaseExpr.ResolvedType <> nil) and
          (ASub.BaseExpr.ResolvedType.Kind in [tyDynArray, tyStaticArray]) and
          (ElemTypeOf(ASub.BaseExpr.ResolvedType) <> nil) then
  begin
    { a module-level array written with its unit (Unit.Arr[I] := V): upstream's
      parser gives the statement the identifier as its base, with the name
      the array has in the program.  A fixed array is its place at a fixed
      address, as one written bare.  A dynamic one is read once, before the
      index and the value, and written through what was read: where the
      index or the value may run code it is kept alive to the statement's
      end, so that neither can free the elements the store goes to. }
    Arr := ASub.BaseExpr.ResolvedType;
    IndexExpr := ASub.IndexExpr;
    ValueExpr := ASub.ValueExpr;
    if Arr.Kind = tyStaticArray then
      GlobalName := TIdentExpr(ASub.BaseExpr).Name
    else
    begin
      Pinned := B.Load(mtPtr, GlobalAddr(TIdentExpr(ASub.BaseExpr).Name));
      if ExprMayCall(ValueExpr) or ExprMayCall(IndexExpr) then
      begin
        B.Retain(ArcKindOf(Arr), B.R(Pinned, mtPtr));
        HoldForStatement(B.R(Pinned, mtPtr), Arr);
      end;
      Inc(FFormats);
      HeldSlot := 'arr' + IntToStr(FFormats);
      B.AddSlot(HeldSlot, 8, 8);
      B.Store(mtPtr, B.R(Pinned, mtPtr), B.R(B.SlotAddr(HeldSlot), mtPtr));
    end;
  end
  else if ASub <> nil then
  begin
    if (not ASub.IsImplicitSelf) or (ASub.ImplicitFieldInfo = nil) or (ASub.BaseExpr <> nil) or
       ASub.IsGlobal or ASub.IsVarParam or (ASub.PropWriteInfo <> nil) or
       (ASub.SetterCall <> nil) then
      Unsupported('element write to an array that is not a field');
    Arr := ASub.ImplicitFieldInfo.TypeDesc;
    IndexExpr := ASub.IndexExpr;
    ValueExpr := ASub.ValueExpr;
    if ASub.ImplicitFieldInfo.IsWeak then
      Unsupported('weak field ' + ASub.ArrayName);
  end
  else
  begin
    if (AField.FieldInfo = nil) or AField.IsClassVarWrite or AField.FieldInfo.IsWeak or
       (AField.IsGlobal and (AField.IsImplicitSelf or (AField.ObjExpr <> nil))) then
      Unsupported('element write to field ' + AField.FieldName + ' of a kind not covered');
    Arr := AField.FieldInfo.TypeDesc;
    if (AField.ObjExpr <> nil) and ExprMayCall(AField.ObjExpr) then
    begin
      { the object comes from a call: upstream makes the call first, once }
      if (Arr = nil) or (Arr.Kind <> tyDynArray) or (AField.ObjExpr.ResolvedType = nil) or
         (AField.ObjExpr.ResolvedType.Kind <> tyClass) then
        Unsupported('element write to field ' + AField.FieldName + ' of a kind not covered');
      RecvOnce := True;
    end;
    IndexExpr := AField.PropIndexExpr;
    ValueExpr := AField.Expr;
  end;
  if (Arr = nil) or not (Arr.Kind in [tyDynArray, tyStaticArray]) or (ElemTypeOf(Arr) = nil) then
    Unsupported('element write to something that is not an array');
  { An index that runs code is in upstream's order already: into a fixed
    array the value comes first, then the index and the place; into a
    dynamic one the index and its check, the value, then the place read
    again and checked again. }
  if IndexExpr = nil then
    Unsupported('element write with no index');
  if Arr.Kind = tyDynArray then
  begin
    if RecvOnce then
      Storage();
    Idx := LowerInt(IndexExpr, 'array index');
    ElemAddr(Storage(), Arr, Idx);
    Value := LowerValueOf(ValueExpr, ElemTypeOf(Arr));
    Owned := FOwned;
    if Owned and Value.IsReg and (Value.Typ = mtPtr) and IsManaged(ElemTypeOf(Arr)) and
       (ElemTypeOf(Arr).Kind in [tyString, tyClass, tyDynArray]) then
      { the value may have shortened the array: the check made again below
        can raise, and upstream then gives back the reference the value
        came with.  It waits in a place the unwinder knows. }
      Parked := NewTempKind(Value, ArcKindOf(ElemTypeOf(Arr)));
  end
  else if ExprMayCall(ValueExpr) and not (IndexExpr is TIntLiteral) then
  begin
    { a value that may run code can change what the index reads: upstream
      takes the index first, with its check, and keeps it }
    Idx := LowerInt(IndexExpr, 'array index');
    if Idx.IsReg then
      Idx := B.R(B.Copy(mtI64, Idx), mtI64);
    Value := LowerValueOf(ValueExpr, ElemTypeOf(Arr));
    Owned := FOwned;
  end
  else
  begin
    Value := LowerValueOf(ValueExpr, ElemTypeOf(Arr));
    Owned := FOwned;
    Idx := LowerInt(IndexExpr, 'array index');
  end;
  Addr := ElemAddr(Storage(), Arr, Idx);
  if Parked <> '' then
  begin
    { past the check: the store takes the reference }
    B.Store(mtPtr, B.Imm(0, mtPtr), B.R(B.SlotAddr(Parked), mtPtr));
    GiveBack(Parked, ArcKindOf(ElemTypeOf(Arr)));
  end;
  StoreAt(Addr, ElemTypeOf(Arr), Value, Owned, False, 'array element');
end;

{ SetLength(Arr, N) on a dynamic array that is a field: the runtime gives
  the elements' new address, which replaces the old.  It needs a routine to
  retain and release elements that are counted. }
procedure TLowerStmt.LowerSetLength(ACall: TProcCall);
var
  Arr, Elem: TTypeDesc;
  N, Storage, P: TMirOperand;
  New: Int;
  Hook: string;
  Target: TASTExpr;
  V: TLocal;
  FAddr: Int;
  FInfo: TFieldInfo;
begin
  if (ACall.Args.Count = 2) and (TASTExpr(ACall.Args.Items[0]).ResolvedType <> nil) and
     (TASTExpr(ACall.Args.Items[0]).ResolvedType.Kind = tyString) then
  begin
    { S := _StringSetLength(S, N): the string, the length, then a new
      string takes the place of the old one }
    Target := TASTExpr(ACall.Args.Items[0]);
    V := nil;
    if (Target is TIdentExpr) and (not TIdentExpr(Target).IsGlobal) and
       (not TIdentExpr(Target).IsImplicitSelf) then
      V := FindVar(TIdentExpr(Target).Name);
    if (V = nil) and IsFieldPlace(Target) then
    begin
      { a field: the string it holds, the length, and what comes back
        takes its place }
      FAddr := B.Copy(mtPtr, FieldPlace(Target, 'SetLength of a string', FInfo));
      if (FInfo = nil) or (FInfo.TypeDesc = nil) or (FInfo.TypeDesc.Kind <> tyString) or
         FInfo.IsWeak or FInfo.IsUnretained then
        Unsupported('SetLength of a string that is not a local');
      P := B.R(B.Load(mtPtr, B.R(FAddr, mtPtr)), mtPtr);
      N := LowerInt(TASTExpr(ACall.Args.Items[1]), 'SetLength');
      New := B.Call('_StringSetLength', mtPtr, [P, N]);
      StoreAt(B.R(FAddr, mtPtr), FInfo.TypeDesc, FreshString(New), True, False, 'SetLength');
      Exit;
    end;
    if V = nil then
      Unsupported('SetLength of a string that is not a local');
    P := ReadVar(V);
    N := LowerInt(TASTExpr(ACall.Args.Items[1]), 'SetLength');
    New := B.Call('_StringSetLength', mtPtr, [P, N]);
    WriteVar(V, FreshString(New), True, 'SetLength');
    Exit;
  end;
  if (ACall.Args.Count <> 2) or (TASTExpr(ACall.Args.Items[0]).ResolvedType = nil) or
     (TASTExpr(ACall.Args.Items[0]).ResolvedType.Kind <> tyDynArray) then
    Unsupported('SetLength of something that is not a dynamic array or a string');
  N := LowerInt(TASTExpr(ACall.Args.Items[1]), 'SetLength');
  Storage := ArrayStorage(TASTExpr(ACall.Args.Items[0]), Arr);
  Elem := ElemTypeOf(Arr);
  Hook := DynElemHook(Elem);
  if Hook = '?' then
    Unsupported('SetLength of an array of ' + Elem.Name);
  P := B.R(B.Load(mtPtr, Storage), mtPtr);
  if Hook = '' then
    New := B.Call('_DynArraySetLength', mtPtr, [P, N, B.Imm(Elem.RawSize(), mtI64)])
  else
    New := B.Call('_DynArraySetLengthM', mtPtr, [P, N, B.Imm(Elem.RawSize(), mtI64),
      B.R(B.SymAddr(Hook), mtPtr)]);
  B.Store(mtPtr, B.R(New, mtPtr), Dup(Storage));
end;

{ Write and WriteLn: one runtime call for each argument, chosen by its type
  as upstream chooses it, to standard output or, after a leading StdErr, to
  standard error.  A string made for the occasion is released once written. }
procedure TLowerStmt.LowerWrite(ACall: TProcCall; ANewline: Boolean);
var
  I, First: Int;
  Fd: Int64;
  Arg: TASTExpr;
  V: TMirOperand;
  Owned: Boolean;
  K: TTypeKind;
begin
  First := 0;
  Fd := 1;
  if (ACall.Args.Count > 0) and (ACall.Args.Items[0] is TIdentExpr) and
     SameText(TIdentExpr(ACall.Args.Items[0]).Name, 'StdErr') then
  begin
    First := 1;
    Fd := 2;
  end;
  for I := First to ACall.Args.Count - 1 do
  begin
    Arg := TASTExpr(ACall.Args.Items[I]);
    if Arg.ResolvedType = nil then
      Unsupported('Write of a value with no type');
    K := Arg.ResolvedType.Kind;
    if K = tyString then
    begin
      V := LowerExpr(Arg);
      Owned := FOwned;
      if V.Typ <> mtPtr then
        Unsupported('Write of a string that is not one');
      B.Call('_SysWriteStr', mtVoid, [B.Imm(Fd, mtI64), V]);
      if Owned then
        B.Release(akString, Dup(V));
    end
    else if K = tyBoolean then
    begin
      V := LowerExpr(Arg);
      if V.Typ <> mtI8 then
        Unsupported('Write of a Boolean that is not one');
      if V.IsReg then
        V := B.R(B.Convert(moZExt, mtI64, V), mtI64)
      else
        V := B.Imm(V.Value, mtI64);
      B.Call('_SysWriteBool', mtVoid, [B.Imm(Fd, mtI64), V]);
    end
    else if KindOf(Arg.ResolvedType) = vkInt then
    begin
      V := LowerInt(Arg, 'Write');
      if K in [tyUInt64, tyUInt32, tyWord] then
        B.Call('_SysWriteUInt64', mtVoid, [B.Imm(Fd, mtI64), V])
      else if K = tyInt64 then
        B.Call('_SysWriteInt64', mtVoid, [B.Imm(Fd, mtI64), V])
      else
        { the runtime reads the low 32 bits }
        B.Call('_SysWriteInt', mtVoid, [B.Imm(Fd, mtI64), V]);
    end
    else if K = tyDouble then
    begin
      { a float goes in its own register, the descriptor in the first }
      V := LowerValueOf(Arg, Arg.ResolvedType);
      if V.Typ <> mtF64 then
        Unsupported('Write of a value of type ' + Arg.ResolvedType.Name);
      B.Call('_SysWriteDouble', mtVoid, [B.Imm(Fd, mtI64), V]);
    end
    else if K = tySingle then
    begin
      V := LowerValueOf(Arg, Arg.ResolvedType);
      if V.Typ <> mtF32 then
        Unsupported('Write of a value of type ' + Arg.ResolvedType.Name);
      B.Call('_SysWriteSingle', mtVoid, [B.Imm(Fd, mtI64), V]);
    end
    else
      Unsupported('Write of a value of type ' + Arg.ResolvedType.Name);
  end;
  if ANewline then
    B.Call('_SysWriteNewline', mtVoid, [B.Imm(Fd, mtI64)]);
end;

{ Inc(V), Dec(V), with an optional step: the step is evaluated first. }
procedure TLowerStmt.LowerIncDec(ACall: TProcCall; AIsInc: Boolean);
var
  V: TLocal;
  Step, Old, Addr: TMirOperand;
  Field: TFieldInfo;
  PlaceType: TTypeDesc;
  Op: TMirOp;
  Sub: TStringSubscriptExpr;
  Arr: TTypeDesc;
begin
  if (ACall.Args.Count >= 1) and (ACall.Args.Count <= 2) and (not ACall.IsPointerStepScaled) and
     (ACall.Args.Items[0] is TStringSubscriptExpr) and
     (TStringSubscriptExpr(ACall.Args.Items[0]).StrExpr.ResolvedType <> nil) and
     (TStringSubscriptExpr(ACall.Args.Items[0]).IndexExpr <> nil) and
     ((TStringSubscriptExpr(ACall.Args.Items[0]).StrExpr.ResolvedType.Kind = tyDynArray) or
      ((TStringSubscriptExpr(ACall.Args.Items[0]).StrExpr.ResolvedType.Kind = tyOpenArray) and
       IsIndexCheck(TStringSubscriptExpr(ACall.Args.Items[0]).IndexExpr)) or
      IsPlainStaticArray(TStringSubscriptExpr(ACall.Args.Items[0]).StrExpr.ResolvedType)) and
     (KindOf(ElemTypeOf(TStringSubscriptExpr(ACall.Args.Items[0]).StrExpr.ResolvedType)) = vkInt) then
  begin
    { an integer element of an array: its place, found and checked once,
      then the step, then the element read, changed and written at its
      width }
    Sub := TStringSubscriptExpr(ACall.Args.Items[0]);
    if not QuietIndex(Sub.IndexExpr) then
      Unsupported('array index that may call');
    Addr := ArrayStorage(Sub.StrExpr, Arr);
    Addr := ElemAddr(Addr, Arr, LowerInt(Sub.IndexExpr, 'array index'));
    PlaceType := ElemTypeOf(Arr);
    if Addr.IsReg then
      Addr := B.R(B.Copy(mtPtr, Addr), mtPtr);
    if ACall.Args.Count = 2 then
      Step := LowerInt(TASTExpr(ACall.Args.Items[1]), 'step')
    else
      Step := B.Imm(1, mtI64);
    Old := LoadAt(Dup(Addr), PlaceType, 'place');
    if AIsInc then Op := moAdd else Op := moSub;
    StoreAt(Dup(Addr), PlaceType, B.R(B.Binary(Op, mtI64, Old, Step), mtI64), False,
      False, 'Inc or Dec');
    Exit;
  end;
  if (ACall.Args.Count >= 1) and (ACall.Args.Count <= 2) and (not ACall.IsPointerStepScaled) and
     (IsFieldPlace(TASTExpr(ACall.Args.Items[0])) or
      IsGlobalPlace(TASTExpr(ACall.Args.Items[0])) or
      IsThreadPlace(TASTExpr(ACall.Args.Items[0]))) then
  begin
    { a field, a global or a thread variable: its address is taken before
      the step is evaluated, and the store is at its type's width }
    if IsThreadPlace(TASTExpr(ACall.Args.Items[0])) then
    begin
      Addr := ThreadAddr(TIdentExpr(ACall.Args.Items[0]).Name);
      PlaceType := TASTExpr(ACall.Args.Items[0]).ResolvedType;
    end
    else if IsGlobalPlace(TASTExpr(ACall.Args.Items[0])) then
    begin
      Addr := GlobalAddr(TIdentExpr(ACall.Args.Items[0]).Name);
      PlaceType := TASTExpr(ACall.Args.Items[0]).ResolvedType;
    end
    else
    begin
      Addr := FieldPlace(TASTExpr(ACall.Args.Items[0]), 'Inc or Dec', Field);
      PlaceType := Field.TypeDesc;
    end;
    if KindOf(PlaceType) <> vkInt then
      Unsupported('Inc or Dec of something that is not an integer');
    if Addr.IsReg then
      Addr := B.R(B.Copy(mtPtr, Addr), mtPtr);
    if ACall.Args.Count = 2 then
      Step := LowerInt(TASTExpr(ACall.Args.Items[1]), 'step')
    else
      Step := B.Imm(1, mtI64);
    Old := LoadAt(Dup(Addr), PlaceType, 'place');
    if AIsInc then Op := moAdd else Op := moSub;
    StoreAt(Dup(Addr), PlaceType, B.R(B.Binary(Op, mtI64, Old, Step), mtI64), False,
      False, 'Inc or Dec');
    Exit;
  end;
  if (ACall.Args.Count >= 1) and (ACall.Args.Count <= 2) and
     (TASTExpr(ACall.Args.Items[0]) is TIdentExpr) and
     (not TIdentExpr(ACall.Args.Items[0]).IsGlobal) and
     (not TIdentExpr(ACall.Args.Items[0]).IsImplicitSelf) then
  begin
    V := FindVar(TIdentExpr(ACall.Args.Items[0]).Name);
    if (V <> nil) and (V.Desc <> nil) and (V.Desc.Kind in [tyPointer, tyPChar]) then
    begin
      { a pointer stepped by bytes: a typed pointer's step arrives scaled.
        With no step given it is one byte, which is right only for a pointer
        to bytes or to nothing in particular. }
      if ACall.Args.Count = 2 then
        Step := LowerInt(TASTExpr(ACall.Args.Items[1]), 'step')
      else
      begin
        if ACall.IsPointerStepScaled or ((V.Desc.Kind = tyPointer) and
           (TPointerTypeDesc(V.Desc).BaseType <> nil) and
           (TPointerTypeDesc(V.Desc).BaseType.ByteSize() <> 1)) then
          Unsupported('Inc or Dec of a typed pointer with no step');
        Step := B.Imm(1, mtI64);
      end;
      if Step.IsReg then
        Step := B.R(B.Convert(moBitcast, mtPtr, Step), mtPtr)
      else
        Step := B.Imm(Step.Value, mtPtr);
      Old := ReadVar(V);
      if AIsInc then Op := moAdd else Op := moSub;
      WriteVar(V, B.R(B.Binary(Op, mtPtr, Old, Step), mtPtr), False, 'Inc or Dec');
      Exit;
    end;
  end;
  if (ACall.Args.Count < 1) or (ACall.Args.Count > 2) or
     (not (TASTExpr(ACall.Args.Items[0]) is TIdentExpr)) or ACall.IsPointerStepScaled then
    Unsupported('Inc or Dec of something that is not a variable');
  V := FindVar(TIdentExpr(ACall.Args.Items[0]).Name);
  if (V = nil) or TIdentExpr(ACall.Args.Items[0]).IsGlobal or
     TIdentExpr(ACall.Args.Items[0]).IsImplicitSelf or (KindOf(V.Desc) <> vkInt) then
    Unsupported('Inc or Dec of something that is not an integer local');
  if ACall.Args.Count = 2 then
    Step := LowerInt(TASTExpr(ACall.Args.Items[1]), 'step')
  else
    Step := B.Imm(1, mtI64);
  Old := ReadVar(V);
  if AIsInc then Op := moAdd else Op := moSub;
  WriteVar(V, B.R(B.Binary(Op, mtI64, Old, Step), mtI64), False, 'Inc or Dec');
end;

{ for V := A to B.  Both bounds are evaluated once and the end is kept at
  the counter's type.  One guard skips an empty range; after the body the
  counter is compared with the end before it is stepped, so it cannot wrap
  past the end of its type, and leaving that way still steps it once. }
{ for B in S over the bytes of a string.  The string is read once and kept
  in a variable the semantic pass added for it, so that the body may change
  S; the variable gives it up when the loop ends, and the routine's exit
  does for a loop left by Exit or an exception. }
{ for X in Coll, Coll a class with an enumerator: the enumerator the
  collection hands over is kept in a variable the front end made for it and
  given back when the routine leaves; each turn asks it to move on and, if
  it did, takes what it stands on.  A collection a call returned is kept
  the same way.  As upstream has it. }
procedure TLowerStmt.LowerForInEnum(AStmt: TForInStmt);
var
  V, E, CV: TLocal;
  Coll, Res: TMirOperand;
  GetE, MoveN, Cur: TMethodDecl;
  CurT: TTypeDesc;
  Head, Body, Done: string;
  IsRec, Raw, GlobRec, Clos: Boolean;
  DestReg, Old: Int;
begin
  Clos := False;
  GetE := TMethodDecl(AStmt.GetEnumDecl);
  MoveN := TMethodDecl(AStmt.MoveNextDecl);
  Cur := TMethodDecl(AStmt.CurrentDecl);
  V := FindVar(AStmt.VarName);
  E := FindVar(AStmt.EnumVarName);
  CurT := Cur.ResolvedReturnType;
  { a record the enumerator stands on is written by the call into the
    loop's variable itself, which gives up what it held first }
  IsRec := (CurT <> nil) and (CurT.Kind = tyRecord) and (not AStmt.VarIsGlobal) and
    (V <> nil) and (V.Desc = CurT) and V.ByRef and (V.Slot = '') and (not V.IsConst);
  { the same in the program's own statements, where the loop's variable and
    the enumerator's are both module-level }
  GlobRec := (CurT <> nil) and (CurT.Kind = tyRecord) and AStmt.VarIsGlobal and (V = nil) and
    (E = nil) and (FSection <> nil) and (AStmt.ResolvedVarType = CurT) and
    (AStmt.EnumVarName <> '') and (GetE.ResolvedReturnType <> nil) and
    (GetE.ResolvedReturnType.Kind = tyClass);
  if GlobRec then
    IsRec := True;
  { an untyped pointer into a variable that holds an object (a TObjectList's
    enumerator): upstream writes the pointer there as it is, with no
    reference taken and none given back for what the variable held, and
    releases the variable on the way out as it does any local }
  Raw := (not IsRec) and (not GlobRec) and (CurT <> nil) and (CurT.Kind = tyPointer) and (not AStmt.VarIsGlobal) and
    (V <> nil) and (V.Desc <> nil) and (V.Desc.Kind = tyClass) and (V.Slot <> '') and
    (not V.ByRef) and (not V.IsConst);
  if GlobRec then
  else if IsRec then
  begin
    if (E = nil) or (E.Slot = '') or E.ByRef or (E.Desc = nil) or (E.Desc.Kind <> tyClass) then
      Unsupported('for-in over an enumerator of a kind not covered');
  end
  else if Raw then
  begin
    if (E = nil) or (E.Slot = '') or E.ByRef or (E.Desc = nil) or (E.Desc.Kind <> tyClass) then
      Unsupported('for-in over an enumerator that is not an object kept in a local');
  end
  else if AStmt.VarIsGlobal then
    Unsupported('for-in over an enumerator, into a variable that is not a local')
  else if (E = nil) or (E.Slot = '') or E.ByRef or (E.Desc = nil) or (E.Desc.Kind <> tyClass) then
    Unsupported('for-in over an enumerator that is not an object kept in a local')
  else if IsRefProc(CurT) and (V <> nil) and IsRefProc(V.Desc) and V.ByRef and (V.Fields <> '') then
    { closures, into a closure variable of the routine }
    Clos := True
  else if (V <> nil) and (V.Desc <> nil) and (CurT <> nil) and
     ((KindOf(V.Desc) <> KindOf(CurT)) or (IsManaged(V.Desc) <> IsManaged(CurT))) then
    Unsupported('for-in over an enumerator whose current value, a ' + CurT.Name +
      ', is not of the kind of the variable, a ' + V.Desc.Name)
  { (a variable of the parent, in a nested routine, is written through the
    place the parent handed over: a string or a value that is not counted) }
  else if (V = nil) or (V.ByRef and not V.HasPlace) or (V.Desc = nil) or
     (V.HasPlace and (CurT <> nil) and IsManaged(CurT) and (CurT.Kind <> tyString)) or
     (CurT = nil) or (CurT.Kind in [tyRecord, tyInterface, tyStaticArray]) or
     IsMethodPtr(CurT) or IsRefProc(CurT) or (KindOf(CurT) = vkNone) or
     (KindOf(V.Desc) <> KindOf(CurT)) or (IsManaged(V.Desc) <> IsManaged(CurT)) or
     (IsManaged(CurT) and not (CurT.Kind in [tyString, tyClass])) then
    Unsupported('for-in over an enumerator of a kind not covered');
  if (GetE.Params.Count <> 0) or (MoveN.Params.Count <> 0) or (Cur.Params.Count <> 0) or
     (KindOf(MoveN.ResolvedReturnType) <> vkBool) or
     (AStmt.CollExpr.ResolvedType = nil) or (AStmt.CollExpr.ResolvedType.Kind <> tyClass) then
    Unsupported('for-in over an enumerator of a kind not covered');
  Coll := LowerExpr(AStmt.CollExpr);
  if Coll.Typ <> mtPtr then
    Unsupported('for-in over an enumerator of a kind not covered');
  if FOwned then
  begin
    CV := FindVar(AStmt.CollVarName);
    if GlobRec or (AStmt.CollVarName = '') or (CV = nil) or (CV.Slot = '') or CV.ByRef then
      Unsupported('for-in over a collection a call returned, with nowhere to keep it');
    Coll := B.R(B.Copy(mtPtr, Coll), mtPtr);
    WriteVar(CV, Dup(Coll), True, 'for-in');
  end;
  Res := LowerCall(GetE, FNoArgs, GetE.Name, Coll, GetE.VTableSlot >= 0);
  if (Res = nil) or (Res.Typ <> mtPtr) then
    Unsupported('for-in over an enumerator of a kind not covered');
  if GlobRec then
    StoreAt(GlobalAddr(AStmt.EnumVarName), GetE.ResolvedReturnType, Res, True, False, 'for-in')
  else
    WriteVar(E, Res, True, 'for-in');
  Head := NewLabel('ficond');
  Body := NewLabel('fibody');
  Done := NewLabel('fiend');
  Jump(Head);
  StartBlock(Head);
  if GlobRec then
    Res := LowerCall(MoveN, FNoArgs, MoveN.Name,
      B.R(B.Load(mtPtr, GlobalAddr(AStmt.EnumVarName)), mtPtr), MoveN.VTableSlot >= 0)
  else
    Res := LowerCall(MoveN, FNoArgs, MoveN.Name, ReadVar(E), MoveN.VTableSlot >= 0);
  if Res = nil then
    Unsupported('for-in over an enumerator of a kind not covered');
  Branch(B.R(B.Compare(moICmp, mcNe, Res, B.Imm(0, Res.Typ)), mtI8), Body, Done);
  StartBlock(Body);
  if IsRec then
  begin
    if GlobRec then
    begin
      DestReg := B.Copy(mtPtr, GlobalAddr(AStmt.VarName));
      FRecDestReg := DestReg;
      Res := LowerCall(Cur, FNoArgs, Cur.Name,
        B.R(B.Load(mtPtr, GlobalAddr(AStmt.EnumVarName)), mtPtr), Cur.VTableSlot >= 0);
    end
    else
    begin
      DestReg := V.Reg;
      FRecDestReg := DestReg;
      Res := LowerCall(Cur, FNoArgs, Cur.Name, ReadVar(E), Cur.VTableSlot >= 0);
    end;
    if (FRecDestReg >= 0) or (Res = nil) or (not Res.IsReg) or (Res.Reg <> DestReg) then
      Unsupported('for-in over an enumerator of a kind not covered');
  end
  else if Clos then
  begin
    { the call leaves its two words in the frame; the variable takes them,
      and what it held is given up afterwards.  As upstream. }
    FClosCall := False;
    Res := LowerCall(Cur, FNoArgs, Cur.Name, ReadVar(E), Cur.VTableSlot >= 0);
    if (Res = nil) or (not FClosCall) or (not Res.IsReg) then
      Unsupported('for-in over an enumerator of a kind not covered');
    FClosCall := False;
    DestReg := B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr));
    Old := B.Load(mtPtr, B.R(DestReg, mtPtr));
    B.Store(mtPtr, B.R(B.Load(mtPtr, Dup(Res)), mtPtr), B.R(V.Reg, mtPtr));
    B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, Dup(Res), B.Imm(8, mtPtr)),
      mtPtr)), mtPtr), B.R(DestReg, mtPtr));
    B.Release(akClass, B.R(Old, mtPtr));
  end
  else
  begin
    Res := LowerCall(Cur, FNoArgs, Cur.Name, ReadVar(E), Cur.VTableSlot >= 0);
    if Res = nil then
      Unsupported('for-in over an enumerator of a kind not covered');
    if Raw then
    begin
      if Res.Typ <> mtPtr then
        Unsupported('for-in over an enumerator of a kind not covered');
      B.Store(mtPtr, Res, AddrOf(V));
    end
    else
      { what the enumerator hands over is the variable's: no reference more }
      WriteVar(V, Res, IsManaged(CurT), 'for-in');
  end;
  FBreakTo.Add(Done);
  FContinueTo.Add(Head);
  NoteLoop();
  LowerStmt(AStmt.Body);
  FBreakTo.Delete(FBreakTo.Count - 1);
  FContinueTo.Delete(FContinueTo.Count - 1);
  Jump(Head);
  StartBlock(Done);
end;

{ A variable declared by a statement of a block.  It starts again each time
  the statement runs: one a closure shares gets a new environment, the one
  before given up, and lives there from then on; any other gives up what it
  held and is zero.  Then its initial value, if it has one.  As upstream. }
procedure TLowerStmt.LowerVarDecl(AStmt: TVarDeclStmt);
var
  Env: TRecordTypeDesc;
  F: TFieldInfo;
  V: TLocal;
  I, E: Int;
  Slot: string;
begin
  if AStmt.IsEnvAllocSite then
  begin
    if (not (AStmt.EnvType is TRecordTypeDesc)) or (AStmt.EnvSlotName = '') or
       (FDecl.BlockEnvTypes = nil) or FDecl.IsAnonThunk then
      Unsupported('block variable a closure shares, of a kind not covered');
    Env := TRecordTypeDesc(AStmt.EnvType);
    Slot := 'l.' + AStmt.EnvSlotName;
    B.Release(akClass, SlotValue(Slot));
    E := B.Call('_ClassAlloc', mtPtr, [B.Imm(Env.TotalSize(), mtI64),
      B.R(B.SymAddr('_FieldCleanup_' + CodegenMangle(Env.Name)), mtPtr)]);
    B.Store(mtPtr, B.R(E, mtPtr), B.R(B.SlotAddr(Slot), mtPtr));
    B.Retain(akClass, B.R(E, mtPtr));
    for I := 0 to Env.Fields.Count - 1 do
    begin
      F := TFieldInfo(Env.Fields.Items[I]);
      V := FindVar(F.Name);
      if (V = nil) or (not V.InEnv) or (not V.ByRef) then
        Unsupported('block variable a closure shares, of a kind not covered');
      B.CopyTo(V.Reg, mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(E, mtPtr),
        B.Imm(F.Offset, mtPtr)), mtPtr));
    end;
  end;
  if (AStmt.Decl = nil) or (AStmt.Decl.Names.Count <> 1) then
    Unsupported('block variable of a kind not covered');
  V := FindVar(AStmt.Decl.Names.Strings[0]);
  if (V = nil) or (V.Desc = nil) then
    Unsupported('block variable of a kind not covered');
  if not V.InEnv then
  begin
    if V.ByRef then
    begin
      { a record or a fixed array with nothing counted: its bytes }
      if (V.Slot <> '') or (V.Fields <> '') or
         not (IsPlainRecord(V.Desc) or IsPlainStaticArray(V.Desc)) then
        Unsupported('block variable of a kind not covered');
      B.Call('memset', mtVoid, [B.R(V.Reg, mtPtr), B.Imm(0, mtI64),
        B.Imm(V.Desc.RawSize(), mtI64)]);
    end
    else if V.Slot <> '' then
    begin
      if not (V.Desc.Kind in [tyString, tyClass, tyDynArray]) then
        Unsupported('block variable of a kind not covered');
      B.Release(ArcKindOf(V.Desc), SlotValue(V.Slot));
      B.Store(mtPtr, B.Imm(0, mtPtr), B.R(B.SlotAddr(V.Slot), mtPtr));
    end
    else
    begin
      if not (KindOf(V.Desc) in [vkInt, vkBool, vkPtr]) or IsManaged(V.Desc) then
        Unsupported('block variable of a kind not covered');
      WriteVar(V, B.Imm(0, ValueType(V.Desc, 'block variable')), False, 'block variable');
    end;
  end;
  if AStmt.InitAssign <> nil then
    LowerStmt(AStmt.InitAssign);
end;

{ for X in S, S a set: the set is worked out once and kept; every member
  it could hold is tried in order, and the body runs for those it holds.
  for X in A, A an array: an index of the loop's own runs over it; a fixed
  array from its first index to its last, a dynamic one while the index is
  below the length it has at that turn.  Each element is read where it is,
  with no check, and given to the variable.  As upstream has it. }
procedure TLowerStmt.LowerForInIndexed(AStmt: TForInStmt);
var
  V, Idx, Mask: TLocal;
  ArrT, ElT: TTypeDesc;
  St, Value, Hit: TMirOperand;
  Head, Body, Yes, Next, Done, Flds, Kept: string;
  Low, Size, HMark, Src: Int;
  OV: TLocal;
  Once, Agg: Boolean;
begin
  Kept := '';
  HMark := 0;
  V := FindVar(AStmt.VarName);
  Idx := FindVar(AStmt.IdxVarName);
  if AStmt.VarIsGlobal or (V = nil) or V.IsConst or (V.Desc = nil) or
     (Idx = nil) or Idx.ByRef or (KindOf(Idx.Desc) <> vkInt) or
     (AStmt.CollExpr.ResolvedType = nil) then
    Unsupported('for-in with variables of a kind not covered');
  Head := NewLabel('ficond');
  Body := NewLabel('fibody');
  Yes := NewLabel('fiyes');
  Next := NewLabel('finext');
  Done := NewLabel('fiend');
  if AStmt.IsSetIter then
  begin
    Mask := FindVar(AStmt.SetMaskVarName);
    if (Mask = nil) or Mask.ByRef or (KindOf(V.Desc) <> vkInt) then
      Unsupported('for-in over a set with variables of a kind not covered');
    if AStmt.SetIsJumbo then
    begin
      if KindOf(Mask.Desc) <> vkPtr then
        Unsupported('for-in over a set with variables of a kind not covered');
      WriteVar(Mask, B.R(B.Copy(mtPtr, LowerBigSet(AStmt.CollExpr)), mtPtr), False, 'for-in');
    end
    else
    begin
      if KindOf(Mask.Desc) <> vkInt then
        Unsupported('for-in over a set with variables of a kind not covered');
      WriteVar(Mask, LowerInt(AStmt.CollExpr, 'set'), False, 'for-in');
    end;
    WriteVar(Idx, B.Imm(0, mtI64), False, 'for-in');
    Jump(Head);
    StartBlock(Head);
    Branch(B.R(B.Compare(moICmp, mcSLt, ReadVar(Idx), B.Imm(AStmt.SetBitCount, mtI64)), mtI8),
      Body, Done);
    StartBlock(Body);
    if AStmt.SetIsJumbo then
      Hit := B.R(B.Convert(moZExt, mtI64, B.R(B.Call('_SetIn', mtI8,
        [ReadVar(Mask), ReadVar(Idx)]), mtI8)), mtI64)
    else
      Hit := B.R(B.Binary(moAnd, mtI64, B.R(B.Binary(moLShr, mtI64, ReadVar(Mask),
        ReadVar(Idx)), mtI64), B.Imm(1, mtI64)), mtI64);
    Branch(B.R(B.Compare(moICmp, mcNe, Hit, B.Imm(0, mtI64)), mtI8), Yes, Next);
    StartBlock(Yes);
    WriteVar(V, ReadVar(Idx), False, 'for-in');
  end
  else
  begin
    Once := ExprMayCall(AStmt.CollExpr);
    if AStmt.IsOpenArrayIter then
    begin
      { an open-array parameter: where its elements start and its last
        index are the routine's own }
      OV := OpenArrayVar(AStmt.CollExpr);
      ElT := TOpenArrayTypeDesc(AStmt.CollExpr.ResolvedType).ElementType;
    end
    else if AStmt.IsArrayIter then
    begin
      if Once or (AStmt.CollExpr.ResolvedType.Kind <> tyStaticArray) then
        Unsupported('for-in over an array of a kind not covered');
      ElT := ElemTypeOf(AStmt.CollExpr.ResolvedType);
    end
    else
    begin
      if AStmt.CollExpr.ResolvedType.Kind <> tyDynArray then
        Unsupported('for-in over an array of a kind not covered');
      { an array a call returns is worked out once, kept for the loop and
        given back after it, as upstream has it }
      if Once and not ArcExprOwnsRef(AStmt.CollExpr) then
        Unsupported('for-in over an array a call gives');
      ElT := ElemTypeOf(AStmt.CollExpr.ResolvedType);
    end;
    Agg := (ElT <> nil) and (ElT.Kind = tyRecord);
    Flds := '';
    if Agg then
    begin
      { a record is copied whole into the loop's variable: what it holds
        gains a reference, what the variable held loses one }
      if (V.Desc <> ElT) or (not V.ByRef) or (V.Slot <> '') or V.InEnv or V.HasPlace or
         V.RefParam then
        Unsupported('for-in over records into a variable that is not a record of the frame');
      if not IsPlainRecord(ElT) then
        Flds := RecordFields(ElT);
    end
    else if (ElT = nil) or (ElT.Kind in [tyStaticArray, tyInterface, tySet]) or
       (ElT.RawSize() > 8) or (KindOf(ElT) = vkNone) or IsMethodPtr(ElT) or IsRefProc(ElT) or
       (KindOf(V.Desc) <> KindOf(ElT)) or (IsManaged(V.Desc) <> IsManaged(ElT)) or
       (IsManaged(ElT) and not (ElT.Kind in [tyString, tyClass])) or
       (ByteSizeOf(V.Desc) <> ByteSizeOf(ElT)) then
      Unsupported('for-in over an array with elements of a kind not covered');
    Size := ElT.RawSize();
    Low := 0;
    if AStmt.IsArrayIter then
      Low := AStmt.ArrayLow;
    HMark := FHeld.Count;
    Kept := '';
    if Once then
    begin
      St := LowerExpr(AStmt.CollExpr);
      if (not FOwned) or (St.Typ <> mtPtr) then
        Unsupported('for-in over an array a call gives');
      HoldTemp(St, AStmt.CollExpr.ResolvedType);
      Kept := FHeld.Strings[HMark];
    end;
    WriteVar(Idx, B.Imm(Low, mtI64), False, 'for-in');
    Jump(Head);
    StartBlock(Head);
    if AStmt.IsOpenArrayIter then
      Branch(B.R(B.Compare(moICmp, mcSLe, ReadVar(Idx), B.R(OV.High, mtI64)), mtI8), Body, Done)
    else if AStmt.IsArrayIter then
      Branch(B.R(B.Compare(moICmp, mcSLe, ReadVar(Idx), B.Imm(AStmt.ArrayHigh, mtI64)), mtI8),
        Body, Done)
    else
    begin
      if Kept <> '' then
        St := SlotValue(Kept)
      else
      begin
        St := LowerExpr(AStmt.CollExpr);
        if FOwned or (St.Typ <> mtPtr) then
          Unsupported('for-in over an array a call gives');
      end;
      Branch(B.R(B.Compare(moICmp, mcSLt, ReadVar(Idx),
        B.R(B.Call('_DynArrayLength', mtI64, [St]), mtI64)), mtI8), Body, Done);
    end;
    StartBlock(Body);
    if AStmt.IsOpenArrayIter then
      St := B.R(OV.Reg, mtPtr)
    else if AStmt.IsArrayIter then
      St := ArrayStorage(AStmt.CollExpr, ArrT)
    else if Kept <> '' then
      St := SlotValue(Kept)
    else
    begin
      St := LowerExpr(AStmt.CollExpr);
      if FOwned or (St.Typ <> mtPtr) then
        Unsupported('for-in over an array a call gives');
    end;
    Value := ReadVar(Idx);
    if Low <> 0 then
      Value := B.R(B.Binary(moSub, mtI64, Value, B.Imm(Low, mtI64)), mtI64);
    Value := B.R(B.Binary(moMul, mtI64, Value, B.Imm(Size, mtI64)), mtI64);
    St := B.R(B.Binary(moAdd, mtPtr, St, B.R(B.Convert(moBitcast, mtPtr, Value), mtPtr)), mtPtr);
    if Agg then
    begin
      Src := B.Copy(mtPtr, St);
      if Flds <> '' then
      begin
        RetainFields(Flds, Src);
        ParkFields(Flds, V.Reg);
      end;
      B.Call('memcpy', mtVoid, [B.R(V.Reg, mtPtr), B.R(Src, mtPtr), B.Imm(Size, mtI64)]);
      if Flds <> '' then
        ReleaseParked(Flds);
    end
    else
      WriteVar(V, LoadAt(St, ElT, 'for-in'), False, 'for-in');
  end;
  FBreakTo.Add(Done);
  FContinueTo.Add(Next);
  NoteLoop();
  LowerStmt(AStmt.Body);
  FBreakTo.Delete(FBreakTo.Count - 1);
  FContinueTo.Delete(FContinueTo.Count - 1);
  Jump(Next);
  StartBlock(Next);
  WriteVar(Idx, B.R(B.Binary(moAdd, mtI64, ReadVar(Idx), B.Imm(1, mtI64)), mtI64), False,
    'for-in');
  Jump(Head);
  StartBlock(Done);
  if Kept <> '' then
    DropTemps(HMark);
end;

procedure TLowerStmt.LowerForInString(AStmt: TForInStmt);
var
  V, Coll, Idx: TLocal;
  Value: TMirOperand;
  Len, Ch: Int;
  Head, HasLen, Test, Body, Next, Done: string;
begin
  if AStmt.IsSetIter or AStmt.IsArrayIter or AStmt.IsDynArrayIter or AStmt.IsOpenArrayIter then
  begin
    LowerForInIndexed(AStmt);
    Exit;
  end;
  if (not AStmt.IsStringIter) and (not AStmt.IsArrayIter) and (not AStmt.IsDynArrayIter) and
     (not AStmt.IsOpenArrayIter) and (not AStmt.IsCodePointIter) and (not AStmt.IsSetIter) and
     (AStmt.GetEnumDecl <> nil) and (AStmt.MoveNextDecl <> nil) and (AStmt.CurrentDecl <> nil) then
  begin
    LowerForInEnum(AStmt);
    Exit;
  end;
  if not AStmt.IsStringIter then
    Unsupported('statement TForInStmt');
  V := FindVar(AStmt.VarName);
  Coll := FindVar(AStmt.CollVarName);
  Idx := FindVar(AStmt.IdxVarName);
  if AStmt.VarIsGlobal or (V = nil) or V.ByRef or (KindOf(V.Desc) <> vkInt) or
     (AStmt.CollVarName = '') or (Coll = nil) or (Coll.Slot = '') or Coll.ByRef or
     (Coll.Desc = nil) or (Coll.Desc.Kind <> tyString) or
     (Idx = nil) or Idx.ByRef or (KindOf(Idx.Desc) <> vkInt) then
    Unsupported('for-in over a string with variables of a kind not covered');
  if not ((AStmt.CollExpr is TIdentExpr) and (not TIdentExpr(AStmt.CollExpr).IsConstant)) then
    Unsupported('for-in over a string that is not a variable');
  Value := LowerExpr(AStmt.CollExpr);
  if FOwned or (Value.Typ <> mtPtr) then
    Unsupported('for-in over a string that is not a variable');
  WriteVar(Coll, Value, False, 'for-in');
  WriteVar(Idx, B.Imm(0, mtI64), False, 'for-in');
  Head := NewLabel('forin');
  HasLen := NewLabel('len');
  Test := NewLabel('test');
  Body := NewLabel('body');
  Next := NewLabel('next');
  Done := NewLabel('done');
  Jump(Head);
  StartBlock(Head);
  { an empty string is nil: its length is not read }
  Len := B.Copy(mtI64, B.Imm(0, mtI64));
  Branch(B.R(B.Compare(moICmp, mcNe, ReadVar(Coll), B.Imm(0, mtPtr)), mtI8), HasLen, Test);
  StartBlock(HasLen);
  B.CopyTo(Len, mtI64, B.R(B.Load(mtI64, B.R(B.Binary(moSub, mtPtr, ReadVar(Coll),
    B.Imm(8, mtPtr)), mtPtr)), mtI64));
  Jump(Test);
  StartBlock(Test);
  Branch(B.R(B.Compare(moICmp, mcSLt, ReadVar(Idx), B.R(Len, mtI64)), mtI8), Body, Done);
  StartBlock(Body);
  Ch := B.Load(mtI8, B.R(B.Binary(moAdd, mtPtr, ReadVar(Coll),
    B.R(B.Convert(moBitcast, mtPtr, ReadVar(Idx)), mtPtr)), mtPtr));
  WriteVar(V, B.R(B.Convert(moZExt, mtI64, B.R(Ch, mtI8)), mtI64), False, 'for-in');
  FBreakTo.Add(Done);
  FContinueTo.Add(Next);
  NoteLoop();
  LowerStmt(AStmt.Body);
  FBreakTo.Delete(FBreakTo.Count - 1);
  FContinueTo.Delete(FContinueTo.Count - 1);
  Jump(Next);
  StartBlock(Next);
  WriteVar(Idx, B.R(B.Binary(moAdd, mtI64, ReadVar(Idx), B.Imm(1, mtI64)), mtI64), False,
    'for-in');
  Jump(Head);
  StartBlock(Done);
  B.Release(akString, ReadVar(Coll));
  B.Store(mtPtr, B.Imm(0, mtPtr), B.R(B.SlotAddr(Coll.Slot), mtPtr));
end;

procedure TLowerStmt.LowerFor(AStmt: TForStmt);
var
  V: TLocal;
  Limit, C: Int;
  Body, Next, Advance, Last, Done: string;
  Op: TMirOp;
  Cond: TMirCond;
  GT: TTypeDesc;

  { the counter: a local, or a module-level variable read and written
    where it is at every step, at its declared width }
  function Counter(): TMirOperand;
  begin
    if V <> nil then
      Result := ReadVar(V)
    else
      Result := LoadAt(GlobalAddr(AStmt.VarName), GT, 'for loop');
  end;

  procedure SetCounter(AValue: TMirOperand);
  begin
    if V <> nil then
      WriteVar(V, AValue, False, 'for loop')
    else
      StoreAt(GlobalAddr(AStmt.VarName), GT, AValue, False, False, 'for loop');
  end;

begin
  V := FindVar(AStmt.VarName);
  if (V = nil) and AStmt.IsGlobal then
  begin
    GT := AStmt.VarType;
    if GT = nil then
      GT := AStmt.StartExpr.ResolvedType;
    if KindOf(GT) <> vkInt then
      Unsupported('for loop over ' + AStmt.VarName);
  end
  else
  begin
    { a variable reached through its address, because something took it, is
      read and written there at every step }
    if AStmt.IsGlobal or (V = nil) or V.IsConst or (KindOf(V.Desc) <> vkInt) then
      Unsupported('for loop over ' + AStmt.VarName);
    GT := V.Desc;
  end;
  SetCounter(LowerInt(AStmt.StartExpr, 'for loop bound'));
  Limit := B.Copy(mtI64, Narrow(LowerInt(AStmt.EndExpr, 'for loop bound'), GT));
  EndFullExpression();
  Body := NewLabel('body');
  Next := NewLabel('next');
  Advance := NewLabel('step');
  Last := NewLabel('last');
  Done := NewLabel('done');
  if AStmt.IsDownTo then
  begin
    Op := moSub;
    if IsUnsignedType(GT) then Cond := mcUGe else Cond := mcSGe;
  end
  else
  begin
    Op := moAdd;
    if IsUnsignedType(GT) then Cond := mcULe else Cond := mcSLe;
  end;
  C := B.Compare(moICmp, Cond, Counter(), B.R(Limit, mtI64));
  Branch(B.R(C, mtI8), Body, Done);
  StartBlock(Body);
  FBreakTo.Add(Done);
  FContinueTo.Add(Next);
  NoteLoop();
  LowerStmt(AStmt.Body);
  FBreakTo.Delete(FBreakTo.Count - 1);
  FContinueTo.Delete(FContinueTo.Count - 1);
  Jump(Next);
  StartBlock(Next);
  C := B.Compare(moICmp, mcEq, Counter(), B.R(Limit, mtI64));
  Branch(B.R(C, mtI8), Last, Advance);
  StartBlock(Advance);
  SetCounter(B.R(B.Binary(Op, mtI64, Counter(), B.Imm(1, mtI64)), mtI64));
  Jump(Body);
  StartBlock(Last);
  SetCounter(B.R(B.Binary(Op, mtI64, Counter(), B.Imm(1, mtI64)), mtI64));
  Jump(Done);
  StartBlock(Done);
end;

{ case over an ordinal: the branches are tried in order, each label compared
  with the low 32 bits of the selector, a range as a signed interval. }
procedure TLowerStmt.LowerCaseStmt(AStmt: TCaseStmt);
var
  Sel, Lo, Hi: TMirOperand;
  Labels: TStringList;
  Branch1: TCaseBranch;
  Value: TASTExpr;
  I, J, C, Sel32: Int;
  ElseL, Done, Next, Mid: string;
  SelOwned: Boolean;
begin
  SelOwned := False;
  if AStmt.IsStringCase then
  begin
    { over a string: each label is compared by the runtime, in order.  The
      selector is read once and kept as it is, with no reference taken.
      One a call or a concatenation made for the occasion is given back
      once the branch is chosen; upstream never releases it (UPSTREAM.md) }
    Sel := LowerExpr(AStmt.Selector);
    if Sel.Typ <> mtPtr then
      Unsupported('case over a string whose selector is not one');
    SelOwned := FOwned;
    FOwned := False;
    Sel32 := B.Copy(mtPtr, Sel);
    EndFullExpression();
  end
  else
  begin
    Sel := LowerInt(AStmt.Selector, 'case selector');
    EndFullExpression();
    if Sel.IsReg then
      Sel32 := B.Convert(moTrunc, mtI32, Sel)
    else
      Sel32 := B.Copy(mtI32, Low32(Sel));
  end;
  ElseL := NewLabel('caseelse');
  Done := NewLabel('caseend');
  Labels := TStringList.Create();
  try
    for I := 0 to AStmt.Branches.Count - 1 do
      Labels.Add(NewLabel('case'));
    for I := 0 to AStmt.Branches.Count - 1 do
    begin
      Branch1 := TCaseBranch(AStmt.Branches.Items[I]);
      for J := 0 to Branch1.Values.Count - 1 do
      begin
        Value := TASTExpr(Branch1.Values.Items[J]);
        Next := NewLabel('casenext');
        if AStmt.IsStringCase then
        begin
          if Value is TSetRangeExpr then
            Unsupported('range of strings as a case label');
          Lo := LowerExpr(Value);
          if FOwned or (Lo.Typ <> mtPtr) then
            Unsupported('case label that is not a string constant');
          C := B.Call('_StringEquals', mtI8, [B.R(Sel32, mtPtr), Lo]);
          Branch(B.R(B.Compare(moICmp, mcNe, B.R(C, mtI8), B.Imm(0, mtI8)), mtI8),
            Labels.Strings[I], Next);
        end
        else if Value is TSetRangeExpr then
        begin
          Lo := Low32(LowerInt(TSetRangeExpr(Value).LowExpr, 'case label'));
          C := B.Compare(moICmp, mcSLt, B.R(Sel32, mtI32), Lo);
          Mid := NewLabel('caselow');
          Branch(B.R(C, mtI8), Next, Mid);
          StartBlock(Mid);
          Hi := Low32(LowerInt(TSetRangeExpr(Value).HighExpr, 'case label'));
          C := B.Compare(moICmp, mcSGt, B.R(Sel32, mtI32), Hi);
          Branch(B.R(C, mtI8), Next, Labels.Strings[I]);
        end
        else
        begin
          Lo := Low32(LowerInt(Value, 'case label'));
          C := B.Compare(moICmp, mcEq, B.R(Sel32, mtI32), Lo);
          Branch(B.R(C, mtI8), Labels.Strings[I], Next);
        end;
        StartBlock(Next);
      end;
    end;
    Jump(ElseL);
    for I := 0 to AStmt.Branches.Count - 1 do
    begin
      StartBlock(Labels.Strings[I]);
      if SelOwned then
        B.Release(akString, B.R(Sel32, mtPtr));
      LowerStmt(TCaseBranch(AStmt.Branches.Items[I]).Stmt);
      Jump(Done);
    end;
    StartBlock(ElseL);
    if SelOwned then
      B.Release(akString, B.R(Sel32, mtPtr));
    LowerStmt(AStmt.ElseStmt);
    Jump(Done);
    StartBlock(Done);
  finally
    Labels.Free();
  end;
end;

procedure TLowerStmt.NoteLoop;
begin
  SetLength(FLoopTry, FBreakTo.Count);
  FLoopTry[FBreakTo.Count - 1] := FTries.Count;
end;

procedure TLowerStmt.PopExcFrame;
begin
  B.CallList('_PopExcFrame', mtVoid, FNoArgs);
end;

{ A jump out of the try statements deeper than ADepth: each frame comes
  off, the innermost first, and a finally block runs as it does at its own
  try statement, with only the statements around that one open. }
procedure TLowerStmt.LeaveTries(ADepth: Int);
var
  Saved: TObjectList;
  Ctx: TTryCtx;
  I: Int;
begin
  if FTries.Count <= ADepth then
    Exit;
  Saved := TObjectList.Create(False);
  try
    while FTries.Count > ADepth do
    begin
      Ctx := TTryCtx(FTries.Items[FTries.Count - 1]);
      Saved.Add(Ctx);
      FTries.Delete(FTries.Count - 1);
      PopExcFrame();
      if Ctx.FinallyBody <> nil then
        LowerFinally(Ctx.FinallyBody);
    end;
    for I := Saved.Count - 1 downto 0 do
      FTries.Add(Saved.Items[I]);
  finally
    Saved.Free();
  end;
end;

{ One copy of a finally block.  A jump that would leave it is refused: on
  the exception path it drops the exception in flight. }
procedure TLowerStmt.LowerFinally(ABody: TCompoundStmt);
var
  SavedLoops: Int;
begin
  SavedLoops := FFinallyLoops;
  FFinallyLoops := FBreakTo.Count;
  Inc(FInFinally);
  LowerStmts(ABody.Stmts);
  Dec(FInFinally);
  FFinallyLoops := SavedLoops;
  if not FOpen then
    StartBlock(NewLabel('dead'));
end;

{ The temporaries taken from entry AFirst of the log up to ALast were used
  inside a try body.  Where an exception comes back to this frame, one of
  them may still hold the reference of the evaluation the exception cut
  short.  A slot taken more than once in the body is released once; one
  that is free holds nil, and releasing it does nothing. }
procedure TLowerStmt.ReleaseTempsSince(AFirst, ALast: Int);
var
  N, M: Int;
  Seen: Boolean;
begin
  for N := ALast - 1 downto AFirst do
  begin
    Seen := False;
    for M := N + 1 to ALast - 1 do
      if FTmpLog.Strings[M] = FTmpLog.Strings[N] then
        Seen := True;
    if not Seen then
      ReleaseTemp(FTmpLog.Strings[N], FTmpLogKinds[N]);
  end;
end;

{ Opens a try and its body's block.  Returns the length of the log of
  temporaries so far; AHandler is the label an exception enters.  The
  exception frame it took is in FLastExcSlot, for the caller to hand back
  when the whole statement is lowered. }
function TLowerStmt.BeginTry(AFinally: TCompoundStmt; out AHandler: string): Int;
var
  Slot, Body: string;
  Ctx: TTryCtx;
begin
  if FFreeExc.Count > 0 then
  begin
    Slot := FFreeExc.Strings[FFreeExc.Count - 1];
    FFreeExc.Delete(FFreeExc.Count - 1);
  end
  else
  begin
    Inc(FExcSlots);
    Slot := 'exc' + IntToStr(FExcSlots);
    B.AddSlot(Slot, 512, 16);
  end;
  FLastExcSlot := Slot;
  Body := NewLabel('try');
  AHandler := NewLabel('caught');
  if not FOpen then
    StartBlock(NewLabel('dead'));
  B.TryBegin(Slot, Body, AHandler);
  FOpen := False;
  StartBlock(Body);
  Ctx := TTryCtx.Create();
  Ctx.FinallyBody := AFinally;
  FTryPool.Add(Ctx);
  FTries.Add(Ctx);
  Result := FTmpLog.Count;
end;

procedure TLowerStmt.LowerTryFinally(AStmt: TTryFinallyStmt);
var
  Caught, Done, Exc: string;
  First, Last, E, RFirst, RLast, R: Int;
begin
  Done := NewLabel('endtry');
  RFirst := FRecLog.Count;
  First := BeginTry(AStmt.FinallyBody, Caught);
  Exc := FLastExcSlot;
  LowerStmts(AStmt.TryBody.Stmts);
  FTries.Delete(FTries.Count - 1);
  Last := FTmpLog.Count;
  RLast := FRecLog.Count;
  if not FOpen then
    StartBlock(NewLabel('dead'));
  PopExcFrame();
  LowerFinally(AStmt.FinallyBody);
  Jump(Done);
  { the exception path: the block runs, then the exception goes on }
  StartBlock(Caught);
  ReleaseTempsSince(First, Last);
  for R := RLast - 1 downto RFirst do
    DropRecordTemp(FRecLog.Strings[R]);
  E := B.CallList('_CurrentException', mtPtr, FNoArgs);
  PopExcFrame();
  LowerFinally(AStmt.FinallyBody);
  B.Call('_Reraise', mtVoid, [B.R(E, mtPtr)]);
  Jump(Done);
  StartBlock(Done);
  FFreeExc.Add(Exc);
end;

procedure TLowerStmt.LowerTryExcept(AStmt: TTryExceptStmt);
var
  Caught, Done, Match, Next, Exc: string;
  First, Last, E, I, T, RFirst, RLast, R: Int;
  H: TExceptHandlerClause;
  V: TLocal;
  Addr: TMirOperand;
begin
  Done := NewLabel('endtry');
  RFirst := FRecLog.Count;
  First := BeginTry(nil, Caught);
  Exc := FLastExcSlot;
  LowerStmts(AStmt.TryBody.Stmts);
  FTries.Delete(FTries.Count - 1);
  Last := FTmpLog.Count;
  RLast := FRecLog.Count;
  if not FOpen then
    StartBlock(NewLabel('dead'));
  PopExcFrame();
  Jump(Done);
  StartBlock(Caught);
  ReleaseTempsSince(First, Last);
  for R := RLast - 1 downto RFirst do
    DropRecordTemp(FRecLog.Strings[R]);
  E := B.CallList('_CurrentException', mtPtr, FNoArgs);
  PopExcFrame();
  if AStmt.Handlers.Count = 0 then
  begin
    { a plain catch-all: the body runs, then the exception is dropped }
    if AStmt.ExceptBody = nil then
      Unsupported('try/except with no handler');
    FHandlerVars.Add('');
    LowerStmts(AStmt.ExceptBody.Stmts);
    FHandlerVars.Delete(FHandlerVars.Count - 1);
    B.Release(akClass, B.R(E, mtPtr));
    Jump(Done);
    StartBlock(Done);
    Exit;
  end;
  for I := 0 to AStmt.Handlers.Count - 1 do
  begin
    H := TExceptHandlerClause(AStmt.Handlers.Items[I]);
    if H.ResolvedType = nil then
      Unsupported('handler for an unresolved type ' + H.TypeName);
    Match := NewLabel('on');
    Next := NewLabel('noton');
    Branch(B.R(B.Call('_IsInstance', mtI8,
      [B.R(E, mtPtr), TypeInfoOf(H.ResolvedType)]), mtI8), Match, Next);
    StartBlock(Match);
    if H.VarName <> '' then
    begin
      { the reference in flight moves into the handler's variable, a local
        of the routine; what an earlier handler left there goes first }
      V := FindVar(H.VarName);
      if (V = nil) and (FSection <> nil) then
      begin
        { no routine to own it: upstream keeps it at module level, and the
          program's teardown gives it up if the program halts in the handler }
        Addr := GlobalAddr(H.VarName);
        if FSection.HandlerGlobals.IndexOf(FEnv.GlobalLabel(H.VarName, FFunc.Name)) < 0 then
          FSection.HandlerGlobals.Add(FEnv.GlobalLabel(H.VarName, FFunc.Name));
        FSection.HandlerNames.Add(H.VarName);
      end
      else
      begin
        if (V = nil) or (V.Slot = '') or V.ByRef or (V.Desc = nil) or (V.Desc.Kind <> tyClass) then
          Unsupported('handler variable ' + H.VarName + ' that is not a class local');
        Addr := B.R(B.SlotAddr(V.Slot), mtPtr);
      end;
      T := B.Load(mtPtr, Addr);
      B.Release(akClass, B.R(T, mtPtr));
      B.Store(mtPtr, B.R(E, mtPtr), Dup(Addr));
    end;
    FHandlerVars.Add(H.VarName);
    LowerStmts(H.Body.Stmts);
    FHandlerVars.Delete(FHandlerVars.Count - 1);
    if H.VarName = '' then
      B.Release(akClass, B.R(E, mtPtr))
    else if (FSection <> nil) and (FindVar(H.VarName) = nil) then
    begin
      { at module level the variable gives the exception up as the handler
        ends, as upstream's does }
      Addr := GlobalAddr(H.VarName);
      T := B.Load(mtPtr, Addr);
      B.Release(akClass, B.R(T, mtPtr));
      B.Store(mtPtr, B.Imm(0, mtPtr), Dup(Addr));
    end;
    Jump(Done);
    StartBlock(Next);
  end;
  if AStmt.ElseBody <> nil then
  begin
    FHandlerVars.Add('');
    LowerStmts(AStmt.ElseBody.Stmts);
    FHandlerVars.Delete(FHandlerVars.Count - 1);
    B.Release(akClass, B.R(E, mtPtr));
  end
  else
    B.Call('_Reraise', mtVoid, [B.R(E, mtPtr)]);
  Jump(Done);
  StartBlock(Done);
  FFreeExc.Add(Exc);
end;

{ Obj.Free() releases the reference a variable or a field of Self holds,
  then clears it. }
procedure TLowerStmt.LowerFree(AStmt: TMethodCallStmt);
var
  Sub: TStringSubscriptExpr;
  Arr: TTypeDesc;
  V: TLocal;
  Addr: TMirOperand;
  T: Int;
  Field: TFieldInfo;
begin
  if AStmt.Args.Count <> 0 then
    Unsupported('Free of something that is not a local or a field of Self');
  if AStmt.IsGlobal then
  begin
    { a module-level variable that holds an object: the same release and clear }
    if (AStmt.ObjExpr <> nil) or AStmt.IsImplicitSelf or (AStmt.ResolvedClassType = nil) or
       (AStmt.ResolvedClassType.Kind <> tyClass) then
      Unsupported('Free of something that is not a local or a field of Self');
    Addr := GlobalAddr(AStmt.ObjectName);
    T := B.Load(mtPtr, Addr);
    B.Store(mtPtr, B.Imm(0, mtPtr), Dup(Addr));
    B.Release(akClass, B.R(T, mtPtr));
    Exit;
  end;
  if (AStmt.ObjExpr <> nil) and (not AStmt.IsImplicitSelf) and IsFieldPlace(AStmt.ObjExpr) and
     not ((AStmt.ObjExpr is TFieldAccessExpr) and
          (TFieldAccessExpr(AStmt.ObjExpr).IsMethodCall or
           (TFieldAccessExpr(AStmt.ObjExpr).PropRead <> nil) or
           (TFieldAccessExpr(AStmt.ObjExpr).PropIndexExpr <> nil) or
           (TFieldAccessExpr(AStmt.ObjExpr).LoweredSubscript <> nil))) then
  begin
    { a field of some object: the same release and clear, at its address }
    Addr := FieldPlace(AStmt.ObjExpr, 'Free', Field);
    if Field.IsWeak or (Field.TypeDesc = nil) or (Field.TypeDesc.Kind <> tyClass) then
      Unsupported('Free of a field that does not hold a class instance');
  end
  else if AStmt.IsImplicitSelf then
  begin
    if (AStmt.ImplicitBaseInfo = nil) or AStmt.ImplicitBaseInfo.IsWeak or
       AStmt.ImplicitBaseInfo.IsUnretained or (AStmt.ImplicitBaseInfo.TypeDesc = nil) or
       (AStmt.ImplicitBaseInfo.TypeDesc.Kind <> tyClass) then
      Unsupported('Free of a field that does not own a class instance');
    Addr := FieldAddr(SelfValue(), AStmt.ImplicitBaseInfo);
  end
  else if (AStmt.ObjExpr is TFieldAccessExpr) and
          (TFieldAccessExpr(AStmt.ObjExpr).PropIndexExpr <> nil) and
          (TFieldAccessExpr(AStmt.ObjExpr).PropRead = nil) and
          (TFieldAccessExpr(AStmt.ObjExpr).FieldInfo <> nil) and
          (TFieldAccessExpr(AStmt.ObjExpr).LoweredSubscript = nil) and
          (not TFieldAccessExpr(AStmt.ObjExpr).IsMethodCall) and
          (TFieldAccessExpr(AStmt.ObjExpr).FieldInfo.TypeDesc <> nil) and
          (TFieldAccessExpr(AStmt.ObjExpr).FieldInfo.TypeDesc.Kind in
             [tyDynArray, tyStaticArray]) then
  begin
    { an element of an array that is a field: the same, at its address }
    if not QuietIndex(TFieldAccessExpr(AStmt.ObjExpr).PropIndexExpr) then
      Unsupported('array index that may call');
    Addr := FieldPlace(AStmt.ObjExpr, 'Free', Field, True);
    if Field.IsWeak or (ElemTypeOf(Field.TypeDesc) = nil) or
       (ElemTypeOf(Field.TypeDesc).Kind <> tyClass) then
      Unsupported('Free of an array element that is not a class instance');
    Addr := ElemAddr(Addr, Field.TypeDesc,
      LowerInt(TFieldAccessExpr(AStmt.ObjExpr).PropIndexExpr, 'array index'));
  end
  else if (AStmt.ObjExpr is TStringSubscriptExpr) and
          (TStringSubscriptExpr(AStmt.ObjExpr).IndexExpr <> nil) and
          (TStringSubscriptExpr(AStmt.ObjExpr).StrExpr.ResolvedType <> nil) and
          (TStringSubscriptExpr(AStmt.ObjExpr).StrExpr.ResolvedType.Kind in
             [tyDynArray, tyStaticArray]) then
  begin
    { an element of an array of objects, dynamic or fixed: the same release and clear,
      at the element's address, its index checked }
    Sub := TStringSubscriptExpr(AStmt.ObjExpr);
    if (ElemTypeOf(Sub.StrExpr.ResolvedType) = nil) or
       (ElemTypeOf(Sub.StrExpr.ResolvedType).Kind <> tyClass) then
      Unsupported('Free of an array element that is not a class instance');
    if not QuietIndex(Sub.IndexExpr) then
      Unsupported('array index that may call');
    Addr := ArrayStorage(Sub.StrExpr, Arr);
    Addr := ElemAddr(Addr, Arr, LowerInt(Sub.IndexExpr, 'array index'));
  end
  else if (AStmt.ObjExpr <> nil) and ((AStmt.ObjExpr is TMethodCallExpr) or
          (AStmt.ObjExpr is TFuncCallExpr) or (AStmt.ObjExpr is TFieldAccessExpr) or
          (AStmt.ObjExpr is TStringSubscriptExpr)) then
  begin
    { what a call or a getter hands over: a reference this statement owns
      and no variable to clear.  Free drops that reference. }
    if (AStmt.ObjExpr.ResolvedType = nil) or (AStmt.ObjExpr.ResolvedType.Kind <> tyClass) then
      Unsupported('Free of something that is not a local or a field of Self');
    Addr := LowerExpr(AStmt.ObjExpr);
    if not FOwned then
      Unsupported('Free of a value this routine does not own');
    B.Release(akClass, Addr);
    Exit;
  end
  else
  begin
    V := nil;
    if AStmt.ObjExpr = nil then
      V := FindVar(AStmt.ObjectName);
    if (V = nil) or (V.Desc = nil) or (V.Desc.Kind <> tyClass) or V.Weak or
       ((V.Slot = '') and not V.ByRef) then
      Unsupported('Free of something that is not a local or a field of Self');
    if V.Slot <> '' then
      Addr := B.R(B.SlotAddr(V.Slot), mtPtr)
    else
      Addr := B.R(V.Reg, mtPtr);    { a var parameter: the caller's variable }
  end;
  { cleared before the release: a destructor finds the place nil }
  T := B.Load(mtPtr, Addr);
  B.Store(mtPtr, B.Imm(0, mtPtr), Dup(Addr));
  B.Release(akClass, B.R(T, mtPtr));
end;

{ raise E: the exception in flight owns one reference - the one a call or a
  constructor hands over, or one taken on a borrowed value.  _Raise does
  not return; what follows it is never reached. }
procedure TLowerStmt.LowerRaise(AStmt: TRaiseStmt);
var
  E: TMirOperand;
  V: TLocal;
  Cur: Int;
  Fetch, Send: string;
  GAddr: Int;
  Owned: Boolean;
begin
  if AStmt.Expr = nil then
  begin
    { raise; sends on the exception being handled.  The handler's variable
      owns it, so the reference moves back out of the variable; one the
      body set to nil falls back to the runtime's current exception. }
    V := nil;
    GAddr := -1;
    if (FHandlerVars.Count > 0) and (FHandlerVars.Strings[FHandlerVars.Count - 1] <> '') then
    begin
      V := FindVar(FHandlerVars.Strings[FHandlerVars.Count - 1]);
      if (V = nil) and (FSection <> nil) then
        GAddr := B.Copy(mtPtr, GlobalAddr(FHandlerVars.Strings[FHandlerVars.Count - 1]))
      else if (V = nil) or (V.Slot = '') then
        Unsupported('raise in a handler whose variable is not a local');
    end;
    if GAddr >= 0 then
    begin
      Cur := B.Copy(mtPtr, B.R(B.Load(mtPtr, B.R(GAddr, mtPtr)), mtPtr));
      Fetch := NewLabel('rrcur');
      Send := NewLabel('rrsend');
      Branch(B.R(B.Compare(moICmp, mcNe, B.R(Cur, mtPtr), B.Imm(0, mtPtr)), mtI8), Send, Fetch);
      StartBlock(Fetch);
      B.CopyTo(Cur, mtPtr, B.R(B.CallList('_CurrentException', mtPtr, FNoArgs), mtPtr));
      Jump(Send);
      StartBlock(Send);
      B.Store(mtPtr, B.Imm(0, mtPtr), B.R(GAddr, mtPtr));
    end
    else if V = nil then
      Cur := B.CallList('_CurrentException', mtPtr, FNoArgs)
    else
    begin
      Cur := B.Copy(mtPtr, SlotValue(V.Slot));
      Fetch := NewLabel('rrcur');
      Send := NewLabel('rrsend');
      Branch(B.R(B.Compare(moICmp, mcNe, B.R(Cur, mtPtr), B.Imm(0, mtPtr)), mtI8), Send, Fetch);
      StartBlock(Fetch);
      B.CopyTo(Cur, mtPtr, B.R(B.CallList('_CurrentException', mtPtr, FNoArgs), mtPtr));
      Jump(Send);
      StartBlock(Send);
      B.Store(mtPtr, B.Imm(0, mtPtr), B.R(B.SlotAddr(V.Slot), mtPtr));
    end;
    B.Call('_Reraise', mtVoid, [B.R(Cur, mtPtr)]);
    Exit;
  end;
  if (AStmt.Expr.ResolvedType = nil) or (AStmt.Expr.ResolvedType.Kind <> tyClass) then
    Unsupported('raise of something that is not a class instance');
  FNoRecvHold := True;
  try
    E := LowerExpr(AStmt.Expr);
  finally
    FNoRecvHold := False;
  end;
  { what the expression read through a temporary (the object a call
    returned, whose field went into the message) is kept for the
    statement's end, which a raise never reaches: it is given back here,
    once the exception has its own reference, as upstream does since
    ef0b6c22 }
  Owned := FOwned;
  if not Owned then
    B.Retain(akClass, E);
  EndFullExpression();
  FOwned := Owned;
  B.Call('_Raise', mtVoid, [Dup(E)]);
end;

procedure TLowerStmt.LowerStmts(AStmts: TObjectList);
var
  I: Int;
begin
  for I := 0 to AStmts.Count - 1 do
    LowerStmt(TASTStmt(AStmts.Items[I]));
end;

{ A statement, and then what the records its calls returned hold: a
  statement gives up the blocks it filled when it ends.  Upstream does the
  same but for one case, kept out: a Break, Continue, Exit or raise that
  leaves a statement which still holds such a record never releases it. }
procedure TLowerStmt.LowerStmt(AStmt: TASTStmt);
var
  Mark: Int;
begin
  Mark := FRecLive.Count;
  if (Mark > 0) and ((AStmt is TBreakStmt) or (AStmt is TContinueStmt) or
     (AStmt is TExitStmt) or (AStmt is TRaiseStmt)) then
    Unsupported('jump out of a statement that holds a record a call returned');
  LowerOneStmt(AStmt);
  FlushRecordTemps(Mark);
end;

procedure TLowerStmt.LowerOneStmt(AStmt: TASTStmt);
var
  IDisc: Int;
  ThenL, ElseL, Join, Head, Body, Done: string;
  Cond, Addr: TMirOperand;
  Call: TProcCall;
  MS: TMethodCallStmt;
  Base: TFieldInfo;
  Own, Quiet: Boolean;
  RecMark, RecIdx: Int;
begin
  if AStmt = nil then
    Exit;
  if FSection <> nil then
  begin
    { a handler's variable is module-level here }
    if (AStmt is TAssignment) and SectionGlobal(TAssignment(AStmt).Name) then
      TAssignment(AStmt).IsGlobal := True
    else if (AStmt is TFieldAssignment) and SectionGlobal(TFieldAssignment(AStmt).RecordName) then
      TFieldAssignment(AStmt).IsGlobal := True
    else if (AStmt is TMethodCallStmt) and (TMethodCallStmt(AStmt).ObjExpr = nil) and
            SectionGlobal(TMethodCallStmt(AStmt).ObjectName) then
      TMethodCallStmt(AStmt).IsGlobal := True;
  end;
  if not FOpen then
    StartBlock(NewLabel('dead'));
  Quiet := FQuietLine;
  FQuietLine := False;
  if (FEnv <> nil) and FEnv.WantLines and (AStmt.Line > 0) and (not Quiet) and
     not (AStmt is TCompoundStmt) then
    { the column rides above the line: a debugger is told both }
    B.Line(AStmt.Line + Int64(AStmt.Col) * MIR_LINE_COLUMN);
  if LoweredSetterCall(AStmt) <> nil then
    { a property write the semantic pass turned into its setter's call:
      that call stands for the statement, as in upstream's backends }
  begin
    FQuietLine := True;
    LowerOneStmt(LoweredSetterCall(AStmt));
  end
  else if LoweredCallStmt(AStmt) <> nil then
    LowerOneStmt(LoweredCallStmt(AStmt))
  else if AStmt is TCompoundStmt then
    LowerStmts(TCompoundStmt(AStmt).Stmts)
  else if AStmt is TAssignment then
    LowerAssignment(TAssignment(AStmt))
  else if AStmt is TIfStmt then
  begin
    RecMark := FRecLive.Count;
    Cond := LowerCondition(TIfStmt(AStmt).Condition);
    { what the condition held is given back once its value is known.
      Upstream does so only for some conditions and keeps the rest to the
      statement's end in the text, where a loop's next turn writes over it
      and a jump out loses it (UPSTREAM.md) }
    EndFullExpression();
    { what a record the condition's calls returned holds is given up before
      the branch, as upstream gives it up once the comparison is made: a
      jump out of either arm then leaves nothing behind.  Not what a call
      with no receiver written returned: upstream keeps what was read from
      it to the end of the statement, and loses it on such a jump. }
    Own := True;
    for RecIdx := RecMark to FRecLive.Count - 1 do
      if Pos(';' + FRecLive.Strings[RecIdx] + ';', FRecLate) >= 0 then
        Own := False;
    if Own then
      FlushRecordTemps(RecMark);
    ThenL := NewLabel('then');
    Join := NewLabel('endif');
    ElseL := Join;
    if TIfStmt(AStmt).ElseStmt <> nil then
      ElseL := NewLabel('else');
    Branch(Cond, ThenL, ElseL);
    StartBlock(ThenL);
    LowerStmt(TIfStmt(AStmt).ThenStmt);
    Jump(Join);
    if TIfStmt(AStmt).ElseStmt <> nil then
    begin
      StartBlock(ElseL);
      LowerStmt(TIfStmt(AStmt).ElseStmt);
      Jump(Join);
    end;
    StartBlock(Join);
  end
  else if AStmt is TForInStmt then
    LowerForInString(TForInStmt(AStmt))
  else if AStmt is TWhileStmt then
  begin
    Head := NewLabel('while');
    Body := NewLabel('body');
    Done := NewLabel('done');
    Jump(Head);
    StartBlock(Head);
    Cond := LowerCondition(TWhileStmt(AStmt).Condition);
    EndFullExpression();
    Branch(Cond, Body, Done);
    StartBlock(Body);
    FBreakTo.Add(Done);
    FContinueTo.Add(Head);
    NoteLoop();
    LowerStmt(TWhileStmt(AStmt).Body);
    FBreakTo.Delete(FBreakTo.Count - 1);
    FContinueTo.Delete(FContinueTo.Count - 1);
    Jump(Head);
    StartBlock(Done);
  end
  else if AStmt is TRepeatStmt then
  begin
    Body := NewLabel('repeat');
    Head := NewLabel('until');
    Done := NewLabel('done');
    Jump(Body);
    StartBlock(Body);
    FBreakTo.Add(Done);
    FContinueTo.Add(Head);
    NoteLoop();
    LowerStmt(TRepeatStmt(AStmt).Body);
    FBreakTo.Delete(FBreakTo.Count - 1);
    FContinueTo.Delete(FContinueTo.Count - 1);
    Jump(Head);
    StartBlock(Head);
    Cond := LowerCondition(TRepeatStmt(AStmt).Condition);
    EndFullExpression();
    Branch(Cond, Done, Body);
    StartBlock(Done);
  end
  else if AStmt is TForStmt then
    LowerFor(TForStmt(AStmt))
  else if AStmt is TCaseStmt then
    LowerCaseStmt(TCaseStmt(AStmt))
  else if AStmt is TExitStmt then
  begin
    if TExitStmt(AStmt).ResultAssign <> nil then
      LowerStmt(TExitStmt(AStmt).ResultAssign)
    else if TExitStmt(AStmt).Value <> nil then
      Unsupported('Exit with a value the analyser did not lower');
    if FInFinally > 0 then
      Unsupported('Exit inside a finally block');
    LeaveTries(0);
    Jump('exit');
  end
  else if AStmt is TBreakStmt then
  begin
    if FBreakTo.Count = 0 then
      Unsupported('Break outside a loop');
    if (FInFinally > 0) and (FBreakTo.Count <= FFinallyLoops) then
      Unsupported('Break out of a finally block');
    LeaveTries(FLoopTry[FBreakTo.Count - 1]);
    Jump(FBreakTo.Strings[FBreakTo.Count - 1]);
  end
  else if AStmt is TContinueStmt then
  begin
    if FContinueTo.Count = 0 then
      Unsupported('Continue outside a loop');
    if (FInFinally > 0) and (FBreakTo.Count <= FFinallyLoops) then
      Unsupported('Continue out of a finally block');
    LeaveTries(FLoopTry[FBreakTo.Count - 1]);
    Jump(FContinueTo.Strings[FContinueTo.Count - 1]);
  end
  else if AStmt is TProcCall then
  begin
    Call := TProcCall(AStmt);
    if Call.IsProcFieldCall then
    begin
      { a field of Self that holds a routine and what it runs on }
      if (Call.ProcFieldInfo = nil) or (FSelfReg < 0) or (Call.ProcFieldInfo.TypeDesc = nil) or
         (Call.ProcFieldInfo.TypeDesc.Kind <> tyProcedural) then
        Unsupported('indirect call ' + Call.Name);
      Cond := LowerIndirectCall(Call.ProcFieldInfo.TypeDesc, Call.Name, False, Call.Args,
        Call.ProcFieldInfo);
      if (Cond <> nil) and IsManaged(TProceduralTypeDesc(Call.ProcFieldInfo.TypeDesc).ReturnType) then
        B.Release(ArcKindOf(TProceduralTypeDesc(Call.ProcFieldInfo.TypeDesc).ReturnType), Cond);
    end
    else if Call.IsIndirectCall then
    begin
      Cond := LowerIndirectCall(Call.ResolvedProcType, Call.Name, Call.IndirectCallIsGlobal,
        Call.Args);
      if (Cond <> nil) and IsManaged(TProceduralTypeDesc(Call.ResolvedProcType).ReturnType) then
        B.Release(ArcKindOf(TProceduralTypeDesc(Call.ResolvedProcType).ReturnType), Cond);
    end
    else if (Call.ResolvedDecl = nil) and (not Call.ResolvesToUserRoutine) and
       SameText(Call.Name, 'Inc') then
      LowerIncDec(Call, True)
    else if (Call.ResolvedDecl = nil) and (not Call.ResolvesToUserRoutine) and
            SameText(Call.Name, 'Dec') then
      LowerIncDec(Call, False)
    else if (Call.ResolvedDecl = nil) and (not Call.ResolvesToUserRoutine) and
            SameText(Call.Name, 'SetLength') then
      LowerSetLength(Call)
    else if IsBuiltinCall(Call, 'WriteLn') then
      LowerWrite(Call, True)
    else if IsBuiltinCall(Call, 'Write') then
      LowerWrite(Call, False)
    else if (Call.ResolvedDecl = nil) and (not Call.ResolvesToUserRoutine) and
            LowerBuiltinProc(Call) then
      { done }
    else if (Call.ResolvedDecl <> nil) and
            IsIntf(TMethodDecl(Call.ResolvedDecl).ResolvedReturnType) then
    begin
      { an interface nobody takes: the call fills two words of the frame,
        and their reference is given back.  As upstream. }
      IDisc := IntfDiscardPlace();
      if Call.IsImplicitSelfMethod then
        LowerCall(TMethodDecl(Call.ResolvedDecl), Call.Args, Call.Name,
          SelfValue(), TMethodDecl(Call.ResolvedDecl).VTableSlot >= 0)
      else
        LowerCall(TMethodDecl(Call.ResolvedDecl), Call.Args, Call.Name);
      IntfDiscard(IDisc);
    end
    else if Call.IsImplicitSelfMethod and (Call.ResolvedDecl <> nil) then
      DiscardResult(LowerCall(TMethodDecl(Call.ResolvedDecl), Call.Args, Call.Name,
        SelfValue(), TMethodDecl(Call.ResolvedDecl).VTableSlot >= 0),
        TMethodDecl(Call.ResolvedDecl))
    else
    begin
      Cond := LowerCall(TMethodDecl(Call.ResolvedDecl), Call.Args, Call.Name);
      DiscardResult(Cond, TMethodDecl(Call.ResolvedDecl));
    end;
  end
  else if AStmt is TFieldAssignment then
    LowerFieldAssignment(TFieldAssignment(AStmt))
  else if AStmt is TMethodCallStmt then
  begin
    MS := TMethodCallStmt(AStmt);
    if MS.IsConstructorCall then
    begin
      { TFoo.Create(...) with the result dropped.  The semantic pass makes
        it a construction through the class as a value: the runtime makes
        the instance with its first reference, the constructor and
        AfterConstruction go through its table of methods, and the
        reference is given back. }
      if (not MS.IsMetaclassDispatch) or MS.IsGlobal or MS.IsVarParam or
         (MS.ResolvedClassType = nil) or (MS.ResolvedClassType.Kind <> tyClass) then
        Unsupported('constructor call');
      if MS.ObjExpr <> nil then
        Cond := LowerExpr(MS.ObjExpr)
      else if (FindVar(MS.ObjectName) <> nil) and (FindVar(MS.ObjectName).Desc <> nil) and
              (FindVar(MS.ObjectName).Desc.Kind = tyMetaClass) then
        Cond := ReadVar(FindVar(MS.ObjectName))
      else
      begin
        if (FindVar(MS.ObjectName) <> nil) or
           (not SameText(MS.ObjectName, MS.ResolvedClassType.Name)) or (FEnv = nil) or
           not FEnv.HasSymbol('typeinfo_' + ClassStem(MS.ResolvedClassType)) then
          Unsupported('constructor call');
        FOwned := False;
        Cond := B.R(B.SymAddr('typeinfo_' + ClassStem(MS.ResolvedClassType)), mtPtr);
      end;
      if FOwned or (Cond.Typ <> mtPtr) then
        Unsupported('constructor call');
      Cond := LowerConstruct(MS.ResolvedClassType, TMethodDecl(MS.ResolvedMethod), MS.Args,
        MS.Name, Cond);
      B.Release(akClass, Cond);
      Exit;
    end;
    if MS.IsGlobal and (MS.IsStaticCall or MS.IsImplicitSelf) then
      Unsupported('member of a global variable');
    if (MS.LoweredCall <> nil) or MS.IsBuiltinToString or MS.IsMetaclassDispatch then
      Unsupported('method call ' + MS.Name + ' of a kind not covered');
    if MS.IsProcFieldCall then
    begin
      { Obj.Field(Args), the field a closure }
      Base := nil;
      if MS.IsImplicitSelf then
        Base := MS.ImplicitBaseInfo;
      Cond := ProcFieldCall(MS.ObjectName, MS.ObjExpr, Base, MS.IsGlobal, MS.ProcFieldInfo,
        MS.Name, MS.Args);
      if (Cond <> nil) and (MS.ProcFieldInfo <> nil) and
         IsManaged(TProceduralTypeDesc(MS.ProcFieldInfo.TypeDesc).ReturnType) then
        B.Release(ArcKindOf(TProceduralTypeDesc(MS.ProcFieldInfo.TypeDesc).ReturnType), Cond);
    end
    else if (MS.ResolvedClassType <> nil) and (MS.ResolvedClassType.Kind = tyInterface) then
    begin
      if MS.IsImplicitSelf and (MS.ImplicitBaseInfo = nil) then
        Unsupported('interface call on a field');
      IDisc := -1;
      if IsIntf(MS.ResolvedReturnTypeDesc) then
        IDisc := IntfDiscardPlace();
      if MS.IsImplicitSelf then
        Cond := LowerIntfCall(MS.ObjectName, MS.ObjExpr, MS.IsGlobal or MS.IsVarParam,
          MS.ResolvedClassType, MS.Name, MS.Args, MS.ResolvedReturnTypeDesc, MS.ImplicitBaseInfo)
      else
        Cond := LowerIntfCall(MS.ObjectName, MS.ObjExpr, MS.IsGlobal or MS.IsVarParam,
          MS.ResolvedClassType, MS.Name, MS.Args, MS.ResolvedReturnTypeDesc);
      { the reference a function returns is dropped }
      if IDisc >= 0 then
        IntfDiscard(IDisc)
      else if (Cond <> nil) and IsManaged(MS.ResolvedReturnTypeDesc) then
        B.Release(ArcKindOf(MS.ResolvedReturnTypeDesc), Cond);
    end
    else if MS.IsStaticCall then
    begin
      if (MS.ResolvedMethod = nil) or (not TMethodDecl(MS.ResolvedMethod).IsStatic) then
        Unsupported('class-level member');
      DiscardResult(LowerCall(TMethodDecl(MS.ResolvedMethod), MS.Args, MS.Name),
        TMethodDecl(MS.ResolvedMethod));
    end
    else if (MS.ResolvedMethod = nil) and SameText(MS.Name, 'Free') then
      LowerFree(MS)
    else
    begin
      Base := nil;
      if MS.IsImplicitSelf then
        Base := MS.ImplicitBaseInfo;
      IDisc := -1;
      if (MS.ResolvedMethod <> nil) and IsIntf(TMethodDecl(MS.ResolvedMethod).ResolvedReturnType) then
        IDisc := IntfDiscardPlace();
      Cond := LowerMemberCall(MS.ObjectName, MS.ObjExpr, Base, TMethodDecl(MS.ResolvedMethod),
        MS.Args, MS.Name, MS.ResolvedClassType, MS.IsGlobal);
      if IDisc >= 0 then
        IntfDiscard(IDisc)
      else
        DiscardResult(Cond, TMethodDecl(MS.ResolvedMethod));
    end;
  end
  else if AStmt is TStaticSubscriptAssign then
    StoreElement(nil, TStaticSubscriptAssign(AStmt))
  else if AStmt is TVarDeclStmt then
    LowerVarDecl(TVarDeclStmt(AStmt))
  else if AStmt is TPointerWriteStmt then
  begin
    { P^ := V: the value, then the pointer, stored at the pointed type's
      width.  A string, an object or an array is stored as into a field:
      the place takes a reference and gives up the one it had.  A whole
      record is copied as into a variable: what its counted fields hold
      gains a reference, what the place's held loses one, then the bytes. }
    if IsRefProc(TPointerWriteStmt(AStmt).BaseTy) and
       ((TPointerWriteStmt(AStmt).ValExpr is TIdentExpr) or
        (TPointerWriteStmt(AStmt).ValExpr is TFieldAccessExpr) or
        (TPointerWriteStmt(AStmt).ValExpr is TDerefExpr)) then
    begin
      { a closure kept somewhere, written through a pointer: where it is
        kept first, then the pointer; its environment gains a reference,
        the one the place named loses one, then the two words }
      FClosPre := ClosurePlace(TPointerWriteStmt(AStmt).ValExpr,
        'closure written through a pointer from something that is not a variable or a field');
      Addr := LowerExpr(TPointerWriteStmt(AStmt).PtrExpr);
      if FOwned or (Addr.Typ <> mtPtr) or (not Addr.IsReg) then
        Unsupported('write through something that is not a pointer');
      AssignClosure(Addr.Reg, TPointerWriteStmt(AStmt).ValExpr, 0);
      Exit;
    end;
    if (TPointerWriteStmt(AStmt).BaseTy = nil) or
       ((TPointerWriteStmt(AStmt).BaseTy.Kind <> tyRecord) and
        (KindOf(TPointerWriteStmt(AStmt).BaseTy) = vkNone)) then
      Unsupported('write through a pointer to something that is not a plain value');
    Cond := LowerValueOf(TPointerWriteStmt(AStmt).ValExpr, TPointerWriteStmt(AStmt).BaseTy);
    Own := FOwned;
    if Own and not IsManaged(TPointerWriteStmt(AStmt).BaseTy) then
      Unsupported('write of a call''s result through a pointer');
    Addr := LowerExpr(TPointerWriteStmt(AStmt).PtrExpr);
    if FOwned or (Addr.Typ <> mtPtr) then
      Unsupported('write through something that is not a pointer');
    StoreAt(Addr, TPointerWriteStmt(AStmt).BaseTy, Cond, Own, False, 'write through a pointer');
  end
  else if AStmt is TRaiseStmt then
    LowerRaise(TRaiseStmt(AStmt))
  else if AStmt is TTryFinallyStmt then
    LowerTryFinally(TTryFinallyStmt(AStmt))
  else if AStmt is TTryExceptStmt then
    LowerTryExcept(TTryExceptStmt(AStmt))
  else if (AStmt is TInheritedCallStmt) and (TInheritedCallStmt(AStmt).ResolvedMethod = nil) then
  begin
    { inherited on a method TObject has no body for does nothing }
  end
  else if AStmt is TInheritedCallStmt then
  begin
    Cond := LowerCall(TMethodDecl(TInheritedCallStmt(AStmt).ResolvedMethod),
      TInheritedCallStmt(AStmt).Args, TInheritedCallStmt(AStmt).Name, SelfValue());
    DiscardResult(Cond, TMethodDecl(TInheritedCallStmt(AStmt).ResolvedMethod));
  end
  else if (AStmt is TExprCallStmt) and (TExprCallStmt(AStmt).Call is TIndirectFuncCallExpr) and
          (TIndirectFuncCallExpr(TExprCallStmt(AStmt).Call).ResolvedProcType is TProceduralTypeDesc) and
          ((TProceduralTypeDesc(TIndirectFuncCallExpr(TExprCallStmt(AStmt).Call).ResolvedProcType).ReturnType = nil) or
           (TProceduralTypeDesc(TIndirectFuncCallExpr(TExprCallStmt(AStmt).Call).ResolvedProcType).ReturnType.Kind
              in [tyString, tyClass, tyDynArray]) or
           (not IsManaged(TProceduralTypeDesc(TIndirectFuncCallExpr(TExprCallStmt(AStmt).Call).ResolvedProcType).ReturnType) and
            (KindOf(TProceduralTypeDesc(TIndirectFuncCallExpr(TExprCallStmt(AStmt).Call).ResolvedProcType).ReturnType)
              in [vkInt, vkBool, vkPtr, vkFloat, vkF32]))) then
  begin
    { a call through an expression, as a statement: a counted result
      nobody takes is given back }
    Cond := LowerExpr(TExprCallStmt(AStmt).Call);
    if (Cond <> nil) and FOwned then
      B.Release(ArcKindOf(TProceduralTypeDesc(
        TIndirectFuncCallExpr(TExprCallStmt(AStmt).Call).ResolvedProcType).ReturnType), Cond);
  end
  else if (AStmt is TExprCallStmt) and
          not (TExprCallStmt(AStmt).Call is TIndirectFuncCallExpr) then
  begin
    { a built-in function used as a statement: evaluated, its result
      dropped.  One that hands over a counted value would have to be
      released as upstream releases it. }
    if (TExprCallStmt(AStmt).Call.ResolvedType = nil) or
       IsManaged(TExprCallStmt(AStmt).Call.ResolvedType) or
       (KindOf(TExprCallStmt(AStmt).Call.ResolvedType) = vkNone) then
      Unsupported('call used as a statement whose result is not a plain value');
    LowerExpr(TExprCallStmt(AStmt).Call);
    if FOwned then
      Unsupported('call used as a statement whose result is owned');
  end
  else
    Unsupported('statement ' + AStmt.ClassName);
  { a simple statement is done: a compound one has let go already }
  if FStmtHeld.Count > 0 then
    EndFullExpression();
end;

end.
