{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.lower;

{ Lowers one analysed routine from the upstream AST to the IR.

  Coverage grows construct by construct.  A routine that uses anything not
  covered raises EMirUnsupported, naming the construct, and the caller leaves
  that routine to the upstream backend.  Covered today:

    * standalone routines (not methods, nested or generic) with up to six
      by-value Int64 or Boolean parameters, an Int64 or Boolean result or none;
    * Int64 and Boolean local variables;
    * assignment, if, while, repeat, for, Exit, Break, Continue, begin..end;
    * integer literals and constants, + - *, comparisons, unary minus, not,
      bitwise and/or/xor on integers, and/or/xor on Booleans when the right
      operand calls nothing (so evaluation order cannot be observed);
    * direct calls to routines with a covered signature.

  A variable is a register, since nothing covered can take its address.
  Locals and Result start at zero, as the language requires (ADR-0102). }

interface

uses
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen,
  mir.types, mir.instr, mir.build;

type
  EMirUnsupported = class(Exception);

{ The caller owns the result.  Raises EMirUnsupported. }
function LowerRoutine(ADecl: TMethodDecl): TMirFunction;

{ The assembly symbol of a routine, as the upstream backend names it. }
function MirRoutineSymbol(ADecl: TMethodDecl): string;

implementation

type
  TLowering = class
  private
    FDecl: TMethodDecl;
    FFunc: TMirFunction;
    B: TMirBuilder;
    FVarNames: TStringList;       { lower-case; index parallels the arrays }
    FVarReg: array of Int;
    FVarTyp: array of TMirType;
    FBreakTo: TStringList;        { stacks of block names, innermost last }
    FContinueTo: TStringList;
    FLabels: Int;
    FOpen: Boolean;               { the current block has no terminator yet }
    procedure Unsupported(const AWhat: string);
    function TypeOf(AType: TTypeDesc; const AWhat: string): TMirType;
    procedure CheckSignature(ADecl: TMethodDecl);
    function NewLabel(const ABase: string): string;
    procedure StartBlock(const AName: string);
    procedure Jump(const ATarget: string);
    procedure Branch(ACond: TMirOperand; const AThen, AElse: string);
    procedure AddVar(const AName: string; AReg: Int; ATyp: TMirType);
    function FindVar(const AName: string): Int;
    function IsPure(AExpr: TASTExpr): Boolean;
    function LowerCall(ADecl: TMethodDecl; AArgs: TObjectList; const AName: string): Int;
    function LowerBinary(AExpr: TBinaryExpr): TMirOperand;
    function LowerExpr(AExpr: TASTExpr): TMirOperand;
    procedure LowerAssignment(AStmt: TAssignment);
    procedure LowerFor(AStmt: TForStmt);
    procedure LowerStmt(AStmt: TASTStmt);
    procedure LowerStmts(AStmts: TObjectList);
  public
    constructor Create(ADecl: TMethodDecl);
    destructor Destroy; override;
    function Run: TMirFunction;
  end;

function MirRoutineSymbol(ADecl: TMethodDecl): string;
begin
  if ADecl.IsExternal and (ADecl.ExternalName <> '') then
    Result := ADecl.ExternalName
  else if ADecl.ResolvedEmitName <> '' then
    Result := CodegenMangle(ADecl.ResolvedEmitName)
  else
    Result := CodegenMangle(ADecl.Name);
end;

constructor TLowering.Create(ADecl: TMethodDecl);
begin
  FDecl := ADecl;
  FVarNames := TStringList.Create();
  FBreakTo := TStringList.Create();
  FContinueTo := TStringList.Create();
  FLabels := 0;
  FOpen := False;
end;

destructor TLowering.Destroy;
begin
  FContinueTo.Free();
  FBreakTo.Free();
  FVarNames.Free();
  B.Free();
  inherited Destroy();
end;

procedure TLowering.Unsupported(const AWhat: string);
begin
  raise EMirUnsupported.Create(AWhat);
end;

function TLowering.TypeOf(AType: TTypeDesc; const AWhat: string): TMirType;
begin
  Result := mtVoid;
  if AType = nil then
    Unsupported(AWhat + ' with no resolved type')
  else if AType.Kind = tyInt64 then
    Result := mtI64
  else if AType.Kind = tyBoolean then
    Result := mtI8
  else
    Unsupported(AWhat + ' of type ' + AType.Name);
end;

procedure TLowering.CheckSignature(ADecl: TMethodDecl);
var
  I: Int;
  P: TMethodParam;
begin
  if ADecl.OwnerTypeName <> '' then
    Unsupported('method ' + ADecl.OwnerTypeName + '.' + ADecl.Name);
  if (ADecl.TypeParams <> nil) or (ADecl.OwnerTypeParams <> nil) then
    Unsupported('generic routine ' + ADecl.Name);
  if ADecl.IsVarArgs or ADecl.IsExternal then
    Unsupported('external routine ' + ADecl.Name);
  if (ADecl.EnclosingDecl <> nil) or ADecl.IsAnonThunk or
     ((ADecl.CapturedVars <> nil) and (ADecl.CapturedVars.Count > 0)) then
    Unsupported('nested routine or closure ' + ADecl.Name);
  if ADecl.Params.Count > 6 then
    Unsupported('more than six parameters in ' + ADecl.Name);
  for I := 0 to ADecl.Params.Count - 1 do
  begin
    P := TMethodParam(ADecl.Params.Items[I]);
    if P.IsVarParam or P.IsOutParam or P.IsConstParam or P.IsOpenArray then
      Unsupported('var, out, const or open-array parameter ' + P.ParamName);
    TypeOf(P.ResolvedType, 'parameter ' + P.ParamName);
  end;
  if ADecl.ResolvedReturnType <> nil then
    TypeOf(ADecl.ResolvedReturnType, 'result');
end;

function TLowering.NewLabel(const ABase: string): string;
begin
  Inc(FLabels);
  Result := ABase + IntToStr(FLabels);
end;

procedure TLowering.StartBlock(const AName: string);
begin
  B.StartBlock(AName);
  FOpen := True;
end;

{ Code after Exit, Break or Continue is unreachable but must still be
  lowered into a well-formed block. }
procedure TLowering.Jump(const ATarget: string);
begin
  if not FOpen then
    StartBlock(NewLabel('dead'));
  B.Br(ATarget);
  FOpen := False;
end;

procedure TLowering.Branch(ACond: TMirOperand; const AThen, AElse: string);
begin
  B.CondBr(ACond, AThen, AElse);
  FOpen := False;
end;

procedure TLowering.AddVar(const AName: string; AReg: Int; ATyp: TMirType);
begin
  FVarNames.Add(LowerCase(AName));
  SetLength(FVarReg, FVarNames.Count);
  SetLength(FVarTyp, FVarNames.Count);
  FVarReg[FVarNames.Count - 1] := AReg;
  FVarTyp[FVarNames.Count - 1] := ATyp;
end;

function TLowering.FindVar(const AName: string): Int;
begin
  Result := FVarNames.IndexOf(LowerCase(AName));
end;

function TLowering.IsPure(AExpr: TASTExpr): Boolean;
begin
  if (AExpr is TIntLiteral) or (AExpr is TIdentExpr) then
    Result := True
  else if AExpr is TBinaryExpr then
    Result := IsPure(TBinaryExpr(AExpr).Left) and IsPure(TBinaryExpr(AExpr).Right)
  else if AExpr is TNotExpr then
    Result := IsPure(TNotExpr(AExpr).Expr)
  else if AExpr is TNegExpr then
    Result := IsPure(TNegExpr(AExpr).Expr)
  else
    Result := False;
end;

{ Returns the result register, or -1 for a procedure. }
function TLowering.LowerCall(ADecl: TMethodDecl; AArgs: TObjectList;
  const AName: string): Int;
var
  Ops: TObjectList;
  I: Int;
  Op: TMirOperand;
  Want, Ret: TMirType;
begin
  Result := -1;
  if ADecl = nil then
    Unsupported('call to built-in or unresolved routine ' + AName);
  CheckSignature(ADecl);
  if AArgs.Count <> ADecl.Params.Count then
    Unsupported('call to ' + AName + ' relying on default arguments');
  Ops := TObjectList.Create(False);
  try
    for I := 0 to AArgs.Count - 1 do
    begin
      Op := LowerExpr(TASTExpr(AArgs.Items[I]));
      Want := TypeOf(TMethodParam(ADecl.Params.Items[I]).ResolvedType, 'argument');
      if Op.Typ <> Want then
        Unsupported('argument conversion in a call to ' + AName);
      Ops.Add(Op);
    end;
    Ret := mtVoid;
    if ADecl.ResolvedReturnType <> nil then
      Ret := TypeOf(ADecl.ResolvedReturnType, 'result');
    Result := B.CallList(MirRoutineSymbol(ADecl), Ret, Ops);
  finally
    Ops.Free();
  end;
end;

function TLowering.LowerBinary(AExpr: TBinaryExpr): TMirOperand;
var
  L, R: TMirOperand;
  Op: TMirOp;
  Cond: TMirCond;
begin
  Result := nil;
  if AExpr.LoweredCall <> nil then
    Unsupported('overloaded operator');
  if (AExpr.Op = boAnd) or (AExpr.Op = boOr) or (AExpr.Op = boXor) then
    if (AExpr.ResolvedType <> nil) and (AExpr.ResolvedType.Kind = tyBoolean) and
       (not IsPure(AExpr.Right)) then
      Unsupported('Boolean operator whose right operand makes a call');
  L := LowerExpr(AExpr.Left);
  R := LowerExpr(AExpr.Right);
  if L.Typ <> R.Typ then
    Unsupported('operands of different types');
  case AExpr.Op of
    boEQ, boNE, boLT, boGT, boLE, boGE:
      begin
        case AExpr.Op of
          boEQ: Cond := mcEq;
          boNE: Cond := mcNe;
          boLT: Cond := mcSLt;
          boGT: Cond := mcSGt;
          boLE: Cond := mcSLe;
        else
          Cond := mcSGe;
        end;
        if (L.Typ = mtI8) and (Cond <> mcEq) and (Cond <> mcNe) then
          Unsupported('ordering comparison of Booleans');
        Result := B.R(B.Compare(moICmp, Cond, L, R), mtI8);
      end;
    boAdd, boSub, boMul, boAnd, boOr, boXor:
      begin
        case AExpr.Op of
          boAdd: Op := moAdd;
          boSub: Op := moSub;
          boMul: Op := moMul;
          boAnd: Op := moAnd;
          boOr:  Op := moOr;
        else
          Op := moXor;
        end;
        if (L.Typ = mtI8) and ((Op = moAdd) or (Op = moSub) or (Op = moMul)) then
          Unsupported('arithmetic on Booleans');
        if (L.Typ = mtI64) and
           ((AExpr.ResolvedType = nil) or (AExpr.ResolvedType.Kind <> tyInt64)) then
          Unsupported('integer operation not typed Int64');
        Result := B.R(B.Binary(Op, L.Typ, L, R), L.Typ);
      end;
  else
    Unsupported('binary operator ' + IntToStr(Ord(AExpr.Op)));
  end;
end;

function TLowering.LowerExpr(AExpr: TASTExpr): TMirOperand;
var
  V: Int;
  Id: TIdentExpr;
  Inner: TMirOperand;
  Call: TFuncCallExpr;
begin
  Result := nil;
  if AExpr is TIntLiteral then
  begin
    if TIntLiteral(AExpr).IsUInt64 then
      Unsupported('unsigned 64-bit literal');
    Result := B.Imm(TIntLiteral(AExpr).Value, mtI64);
  end
  else if AExpr is TIdentExpr then
  begin
    Id := TIdentExpr(AExpr);
    if Id.LoweredExpr <> nil then
      Unsupported('property read ' + Id.Name);
    if Id.IsConstant then
    begin
      if (Id.ResolvedType <> nil) and (Id.ResolvedType.Kind = tyBoolean) then
        Result := B.Imm(Id.ConstValue, mtI8)
      else if (Id.ResolvedType <> nil) and
              ((Id.ResolvedType.Kind = tyInt64) or (Id.ResolvedType.Kind = tyInteger)) then
        Result := B.Imm(Id.ConstValue, mtI64)
      else
        Unsupported('constant ' + Id.Name);
    end
    else
    begin
      V := FindVar(Id.Name);
      if (V < 0) or Id.IsGlobal or Id.IsImplicitSelf or Id.IsImplicitSelfMethod or
         Id.IsMetaclassRef or (Id.QualifierUnit <> '') then
        Unsupported('identifier ' + Id.Name + ' that is not a local or parameter');
      Result := B.R(FVarReg[V], FVarTyp[V]);
    end;
  end
  else if AExpr is TBinaryExpr then
    Result := LowerBinary(TBinaryExpr(AExpr))
  else if AExpr is TNotExpr then
  begin
    Inner := LowerExpr(TNotExpr(AExpr).Expr);
    if Inner.Typ <> mtI8 then
      Unsupported('not on an integer');
    Result := B.R(B.Binary(moXor, mtI8, Inner, B.Imm(1, mtI8)), mtI8);
  end
  else if AExpr is TNegExpr then
  begin
    if TNegExpr(AExpr).LoweredCall <> nil then
      Unsupported('overloaded operator');
    Inner := LowerExpr(TNegExpr(AExpr).Expr);
    if Inner.Typ <> mtI64 then
      Unsupported('negation of a non-integer');
    Result := B.R(B.Binary(moSub, mtI64, B.Imm(0, mtI64), Inner), mtI64);
  end
  else if AExpr is TFuncCallExpr then
  begin
    Call := TFuncCallExpr(AExpr);
    V := LowerCall(TMethodDecl(Call.ResolvedDecl), Call.Args, Call.Name);
    if V < 0 then
      Unsupported('procedure ' + Call.Name + ' used as a value');
    Result := B.R(V, TypeOf(TMethodDecl(Call.ResolvedDecl).ResolvedReturnType, 'result'));
  end
  else
    Unsupported('expression ' + AExpr.ClassName);
end;

procedure TLowering.LowerAssignment(AStmt: TAssignment);
var
  V: Int;
  Value: TMirOperand;
begin
  if AStmt.IsGlobal or AStmt.IsVarParam or AStmt.IsThreadVar or
     (AStmt.ImplicitSelfField <> nil) or (AStmt.SetterCall <> nil) or
     (AStmt.QualifierUnit <> '') then
    Unsupported('assignment to ' + AStmt.Name + ', which is not a local');
  V := FindVar(AStmt.Name);
  if V < 0 then
    Unsupported('assignment to ' + AStmt.Name + ', which is not a local');
  Value := LowerExpr(AStmt.Expr);
  if Value.Typ <> FVarTyp[V] then
    Unsupported('assignment with a conversion');
  B.CopyTo(FVarReg[V], FVarTyp[V], Value);
end;

{ for V := A to B: both bounds are evaluated once.  The step is taken only
  after V has been compared with the bound, so V never passes it. }
procedure TLowering.LowerFor(AStmt: TForStmt);
var
  V, Limit, C: Int;
  First, Last: TMirOperand;
  Head, Body, Step, Advance, Done: string;
  Op: TMirOp;
  Cond: TMirCond;
begin
  V := FindVar(AStmt.VarName);
  if AStmt.IsGlobal or (V < 0) or (FVarTyp[V] <> mtI64) then
    Unsupported('for loop over ' + AStmt.VarName);
  First := LowerExpr(AStmt.StartExpr);
  if First.Typ <> mtI64 then
    Unsupported('for loop bound that is not Int64');
  B.CopyTo(FVarReg[V], mtI64, First);
  Last := LowerExpr(AStmt.EndExpr);
  if Last.Typ <> mtI64 then
    Unsupported('for loop bound that is not Int64');
  Limit := B.Copy(mtI64, Last);
  Head := NewLabel('for');
  Body := NewLabel('body');
  Step := NewLabel('step');
  Advance := NewLabel('next');
  Done := NewLabel('done');
  if AStmt.IsDownTo then
  begin
    Cond := mcSGe;
    Op := moSub;
  end
  else
  begin
    Cond := mcSLe;
    Op := moAdd;
  end;
  Jump(Head);
  StartBlock(Head);
  C := B.Compare(moICmp, Cond, B.R(FVarReg[V], mtI64), B.R(Limit, mtI64));
  Branch(B.R(C, mtI8), Body, Done);
  StartBlock(Body);
  FBreakTo.Add(Done);
  FContinueTo.Add(Step);
  LowerStmt(AStmt.Body);
  FBreakTo.Delete(FBreakTo.Count - 1);
  FContinueTo.Delete(FContinueTo.Count - 1);
  Jump(Step);
  StartBlock(Step);
  C := B.Compare(moICmp, mcEq, B.R(FVarReg[V], mtI64), B.R(Limit, mtI64));
  Branch(B.R(C, mtI8), Done, Advance);
  StartBlock(Advance);
  C := B.Binary(Op, mtI64, B.R(FVarReg[V], mtI64), B.Imm(1, mtI64));
  B.CopyTo(FVarReg[V], mtI64, B.R(C, mtI64));
  Jump(Body);
  StartBlock(Done);
end;

procedure TLowering.LowerStmts(AStmts: TObjectList);
var
  I: Int;
begin
  for I := 0 to AStmts.Count - 1 do
    LowerStmt(TASTStmt(AStmts.Items[I]));
end;

procedure TLowering.LowerStmt(AStmt: TASTStmt);
var
  ThenL, ElseL, Join, Head, Body, Done: string;
  Cond: TMirOperand;
  Call: TProcCall;
begin
  if AStmt = nil then
    Exit;
  if not FOpen then
    StartBlock(NewLabel('dead'));
  if AStmt is TCompoundStmt then
    LowerStmts(TCompoundStmt(AStmt).Stmts)
  else if AStmt is TAssignment then
    LowerAssignment(TAssignment(AStmt))
  else if AStmt is TIfStmt then
  begin
    Cond := LowerExpr(TIfStmt(AStmt).Condition);
    if Cond.Typ <> mtI8 then
      Unsupported('condition that is not Boolean');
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
  else if AStmt is TWhileStmt then
  begin
    Head := NewLabel('while');
    Body := NewLabel('body');
    Done := NewLabel('done');
    Jump(Head);
    StartBlock(Head);
    Cond := LowerExpr(TWhileStmt(AStmt).Condition);
    if Cond.Typ <> mtI8 then
      Unsupported('condition that is not Boolean');
    Branch(Cond, Body, Done);
    StartBlock(Body);
    FBreakTo.Add(Done);
    FContinueTo.Add(Head);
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
    LowerStmt(TRepeatStmt(AStmt).Body);
    FBreakTo.Delete(FBreakTo.Count - 1);
    FContinueTo.Delete(FContinueTo.Count - 1);
    Jump(Head);
    StartBlock(Head);
    Cond := LowerExpr(TRepeatStmt(AStmt).Condition);
    if Cond.Typ <> mtI8 then
      Unsupported('condition that is not Boolean');
    Branch(Cond, Done, Body);
    StartBlock(Done);
  end
  else if AStmt is TForStmt then
    LowerFor(TForStmt(AStmt))
  else if AStmt is TExitStmt then
  begin
    if TExitStmt(AStmt).ResultAssign <> nil then
      LowerStmt(TExitStmt(AStmt).ResultAssign)
    else if TExitStmt(AStmt).Value <> nil then
      Unsupported('Exit with a value the analyser did not lower');
    Jump('exit');
  end
  else if AStmt is TBreakStmt then
  begin
    if FBreakTo.Count = 0 then
      Unsupported('Break outside a loop');
    Jump(FBreakTo.Strings[FBreakTo.Count - 1]);
  end
  else if AStmt is TContinueStmt then
  begin
    if FContinueTo.Count = 0 then
      Unsupported('Continue outside a loop');
    Jump(FContinueTo.Strings[FContinueTo.Count - 1]);
  end
  else if AStmt is TProcCall then
  begin
    Call := TProcCall(AStmt);
    if (Call.LoweredCall <> nil) or Call.IsIndirectCall or Call.IsImplicitSelfMethod or
       Call.IsProcFieldCall then
      Unsupported('indirect or method call ' + Call.Name);
    LowerCall(TMethodDecl(Call.ResolvedDecl), Call.Args, Call.Name);
  end
  else
    Unsupported('statement ' + AStmt.ClassName);
end;

function TLowering.Run: TMirFunction;
var
  I, J, Reg: Int;
  P: TMethodParam;
  D: TVarDecl;
  Ret, T: TMirType;
  Body: TBlock;
begin
  CheckSignature(FDecl);
  Body := FDecl.Body;
  if (Body = nil) or FDecl.NoStackFrame or FDecl.IsUnitSection then
    Unsupported('routine without an ordinary body');
  if (FDecl.EnvCaptured <> nil) and (FDecl.EnvCaptured.Count > 0) then
    Unsupported('routine whose locals a closure captures');
  if Body.ProcDecls.Count > 0 then
    Unsupported('routine with nested routines');
  if Body.TypeDecls.Count > 0 then
    Unsupported('routine with local types');

  Ret := mtVoid;
  if FDecl.ResolvedReturnType <> nil then
    Ret := TypeOf(FDecl.ResolvedReturnType, 'result');
  FFunc := TMirFunction.Create(MirRoutineSymbol(FDecl), Ret);
  try
    B := TMirBuilder.Create(FFunc);
    for I := 0 to FDecl.Params.Count - 1 do
    begin
      P := TMethodParam(FDecl.Params.Items[I]);
      T := TypeOf(P.ResolvedType, 'parameter');
      AddVar(P.ParamName, B.AddParam(T), T);
    end;
    StartBlock('entry');
    if Ret <> mtVoid then
    begin
      Reg := B.Copy(Ret, B.Imm(0, Ret));
      AddVar('Result', Reg, Ret);
    end;
    for I := 0 to Body.Decls.Count - 1 do
    begin
      D := TVarDecl(Body.Decls.Items[I]);
      if D.IsGlobal or D.IsThreadVar or D.IsBlockScoped or (D.InitConst <> nil) then
        Unsupported('local declaration that is not a plain variable');
      T := TypeOf(D.ResolvedType, 'local');
      for J := 0 to D.Names.Count - 1 do
      begin
        Reg := B.Copy(T, B.Imm(0, T));
        AddVar(D.Names.Strings[J], Reg, T);
      end;
    end;
    LowerStmts(Body.Stmts);
    Jump('exit');
    StartBlock('exit');
    if Ret = mtVoid then
      B.RetVoid()
    else
      B.Ret(Ret, B.R(FVarReg[FindVar('Result')], Ret));
    Result := FFunc;
  except
    FFunc.Free();
    raise;
  end;
end;

function LowerRoutine(ADecl: TMethodDecl): TMirFunction;
var
  L: TLowering;
begin
  L := TLowering.Create(ADecl);
  try
    Result := L.Run();
  finally
    L.Free();
  end;
end;

end.
