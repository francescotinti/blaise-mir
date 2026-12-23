{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.lower;

(* Lowers one analysed routine from the upstream AST to the IR.

  Coverage grows construct by construct.  A routine that uses anything not
  covered raises EMirUnsupported, naming the construct, and the caller leaves
  that routine to the upstream backend.  Covered today:

    * standalone routines and the methods of classes, constructors and
      destructors included (not nested, generic, static or record methods),
      with any number of parameters;
    * values of the integer types of every width, enumerations, Boolean,
      unmanaged pointers, class references and strings, as parameters (by
      value, const, var or out), locals and results;
    * assignment, if, while, repeat, for, case, Exit, Break, Continue,
      begin..end, Inc and Dec;
    * try/finally and try/except with their on clauses, raise; inside a
      handler (not a jump that leaves a finally block);
    * integer arithmetic including div, mod and the shifts, comparisons,
      short-circuit Boolean operators, Ord and casts between integer types;
    * fields of class instances, read and written, also through an implicit
      Self;
    * string literals, Length and equality of strings, concatenation and
      the runtime's string routines, Format over integers, Booleans and
      strings, S[I], casts between class references and pointers, is;
    * X in [a set literal];
    * records with nothing reference-counted in them, as locals, parameters
      (by value, const, var, out) and fields, with their fields read and
      written and whole records copied (not as results); a record holding
      strings or objects where it is only an address: a field of an object
      or a var parameter, its fields read and written;
    * Free on a local, a var parameter or a field of any object; SizeOf;
      the runtime's path and file routines over one string;
    * arrays that are fields, dynamic or static: elements read and written
      with upstream's range checks, Length, High and Low, SetLength;
    * dynamic arrays as values, counted like strings: locals, parameters,
      results, whole assignment; tables of constants, read;
    * SetLength of a local string; P[I] on a PChar, read and written;
    * pointers: arithmetic in bytes (the semantic pass scales a typed
      pointer's step), P^ read and written for a plain pointed type, casts
      between pointer types, Inc and Dec, OrdAt;
    * Write and WriteLn of strings, Booleans and integers; static methods
      and static variables of a class; ClassName;
    * module-level variables whose label is certain: read, written, stepped
      with Inc and Dec, passed by reference, and their fields;
    * constructor calls, Free on a local or a field of Self, raise;
    * arguments passed by reference from locals and parameters;
    * direct calls passing arguments by value; method calls, dispatched
      through the vtable when the method is virtual; inherited calls; reads
      of properties backed by a getter.

  Integer semantics follow the upstream backends ("Integer expression width"
  in upstream's docs/language-rationale.adoc): an integer expression is
  computed at 64 bits; a value is brought back to its type's width when it is
  stored, when it is a 32-bit shift, and when a comparison mixes a narrow
  operand with a 64-bit one.  A comparison of two narrow operands looks at
  their low 32 bits only.

  A by-value variable of an unmanaged type is a register, since nothing
  covered takes its address, and holds its value extended from the
  variable's type.  Locals and Result start at zero, as the language requires
  (ADR-0102).

  Reference counting follows the upstream backends.  A class reference or a
  string the routine keeps lives in a managed slot of the frame: a by-value
  parameter is retained on entry and released on exit, a local is released
  on exit, and Result is handed to the caller.  Storing a borrowed value
  (a variable, a const parameter) retains it; storing the result of a call
  takes over the reference the call returned.  Either way the value stored
  before is released.  A call's result passed straight on as an argument is
  kept in a managed slot of its own across the call that uses it and
  released right after, so an exception in that call does not leak it. *)

interface

uses
  Classes, SysUtils, contnrs, uAST, uSymbolTable, blaise.codegen, blaise.codegen.arcshapes,
  mir.types, mir.instr, mir.build, mir.lower.base, mir.lower.stmt;

{ The caller owns the result.  Raises EMirUnsupported.  Without AEnv a
  routine that needs a literal or a type's symbol is refused. }
function LowerRoutine(ADecl: TMethodDecl; AEnv: TMirEnv = nil): TMirFunction;

{ The same for statements that are no routine's body: AStmts (nil for none)
  between what ASection does before and after. }
function LowerSection(AStmts: TObjectList; ASection: TMirSection; AEnv: TMirEnv): TMirFunction;

implementation

type
  TLowering = class(TLowerStmt)
  private
    procedure TellVars(AParams: Int);
  public
    function Run: TMirFunction;
  end;


{ The variables of the source, for a debugger: for each, the slot or the
  register that holds it for as long as the routine runs.  A slot the
  routine made for the variable holds the variable itself; a register holds
  its value, or its address when the variable is reached by reference or is
  not a single value. }
procedure TLowering.TellVars(AParams: Int);
const
  KINDS: array[0..5] of string = ('r.', 'i.', 'm.', 'k.', 'a.', 'c.');
var
  I, K: Int;
  V: TLocal;
  D: TMirDebugVar;
  P: TMethodParam;
  Low: string;
  Shared: Boolean;
  Found: TObjectList;
  Best: Int;

  { Where upstream lists a variable the routine reaches in its parent or
    in the environment: before everything else, in the order they are
    named.  -1 for a variable that is the routine's own. }
  function Reached(const AName: string): Int;
  var
    C: Int;
  begin
    Result := -1;
    if FDecl.CapturedVars <> nil then
      for C := 0 to FDecl.CapturedVars.Count - 1 do
        if SameText(FDecl.CapturedVars.Strings[C], AName) then
          Exit(C);
    if FDecl.EnvCaptured <> nil then
      for C := 0 to FDecl.EnvCaptured.Count - 1 do
        if SameText(FDecl.EnvCaptured.Strings[C], AName) then
          Exit(1000 + C);
  end;

begin
  Found := TObjectList.Create(False);
  if FSelfReg >= 0 then
  begin
    D := TMirDebugVar.Create();
    D.Name := 'Self';
    D.Reg := FSelfReg;
    D.HighReg := -1;
    D.Slot := FSelfSlot;
    D.IsParam := True;
    D.Order := 100000;
    if FDecl.EnvCaptured <> nil then
      for K := 0 to FDecl.EnvCaptured.Count - 1 do
        if SameText(FDecl.EnvCaptured.Strings[K], 'Self') then
        begin
          { the environment's: not an argument, and typed as its field is }
          D.IsParam := False;
          if FDecl.EnvType <> nil then
            D.Desc := TRecordTypeDesc(FDecl.EnvType).FindField('Self').TypeDesc;
        end;
    Found.Add(D);
  end;
  for I := 0 to FVars.Count - 1 do
  begin
    V := TLocal(FVars.Items[I]);
    if (FSelfReg >= 0) and SameText(V.Name, 'Self') then
      Continue;
    { the compiler's own variables are not the program's, as in upstream }
    if (V.Name = '') or (V.Name[0] = 95) then
      Continue;
    Low := FVarNames.Strings[I];
    { what the routine shares with its closures lives in the environment;
      upstream describes it in the closures only }
    Shared := False;
    if (FDecl.EnvCaptured <> nil) and (not FDecl.IsAnonThunk) then
      for K := 0 to FDecl.EnvCaptured.Count - 1 do
        if SameText(FDecl.EnvCaptured.Strings[K], V.Name) then
          Shared := True;
    if Shared then
    begin
      if FFunc.FindSlot('d.' + Low) = nil then
        Continue;
      D := TMirDebugVar.Create();
      D.Name := V.Name;
      D.Desc := TRecordTypeDesc(FDecl.EnvType).FindField(V.Name).TypeDesc;
      D.Reg := -1;
      D.HighReg := -1;
      D.Slot := 'd.' + Low;
      D.Indirect := True;
      D.Order := Reached(V.Name);
      Found.Add(D);
      Continue;
    end;
    D := TMirDebugVar.Create();
    D.Name := V.Name;
    D.Desc := V.Desc;
    D.Reg := V.Reg;
    D.HighReg := -1;
    D.Slot := V.Slot;
    if (D.Slot = '') and (Low = 'result') and (FFunc.FindSlot('r.result') <> nil) then
      D.Slot := 'r.result';
    if (D.Slot = '') and (Low <> 'result') then
      for K := 0 to High(KINDS) do
        if FFunc.FindSlot(KINDS[K] + Low) <> nil then
        begin
          D.Slot := KINDS[K] + Low;
          Break;
        end;
    if D.Slot = '' then
      D.Indirect := V.ByRef or ((V.Desc <> nil) and (KindOf(V.Desc) = vkNone) and not V.IsOpen);
    if V.IsOpen then
    begin
      D.IsOpen := True;
      D.HighReg := V.High;
    end;
    { in upstream's order: what is reached outside, Self, the arguments,
      Result, the locals }
    if Reached(V.Name) >= 0 then
      D.Order := Reached(V.Name)
    else if I < AParams then
      D.Order := 200000 + I
    else if Low = 'result' then
      D.Order := 300000
    else
      D.Order := 400000 + I;
    if I < AParams then
    begin
      P := TMethodParam(FDecl.Params.Items[I]);
      D.IsParam := True;
      D.IsVarParam := P.IsVarParam;
      D.IsConstParam := P.IsConstParam;
    end;
    if (D.Slot = '') and (D.Reg < 0) then
      D.Free()
    else
      Found.Add(D);
  end;
  FFunc.DebugVars := TObjectList.Create(True);
  while Found.Count > 0 do
  begin
    Best := 0;
    for I := 1 to Found.Count - 1 do
      if TMirDebugVar(Found.Items[I]).Order < TMirDebugVar(Found.Items[Best]).Order then
        Best := I;
    FFunc.DebugVars.Add(Found.Items[Best]);
    Found.Delete(Best);
  end;
  Found.Free();
end;

function TLowering.Run: TMirFunction;
var
  I, J, Params, DbgI: Int;
  P: TMethodParam;
  D: TVarDecl;
  Ret, T: TMirType;
  NCaps, NCapVars, K, EnvN, EnvA: Int;
  EnvV: TLocal;
  CapReg: array[0..23] of Int;
  CapV: array[0..23] of TLocal;
  CapTwice: array[0..23] of Boolean;
  CapDesc: TTypeDesc;
  CapRef, CapConst, CapParam: Boolean;
  Outer: TMethodDecl;
  RecRet, RecSret, IntfRet, ClosRet: Boolean;
  RLo, RHi: TMirType;
  RWord, RWord2: TMirOperand;
  SretReg: Int;
  Body: TBlock;
  V: TLocal;
begin
  CheckSignature(FDecl, False);
  Body := FDecl.Body;
  if (Body = nil) or FDecl.NoStackFrame or FDecl.IsUnitSection then
    Unsupported('routine without an ordinary body');
  { closures that share nothing with the routine but Self: the environment
    holds Self alone, and every variable stays where it is }
  if not EnvCovered(FDecl) then
    Unsupported('routine whose locals a closure captures: ' + EnvRefusal(FDecl));
  if (FDecl.EnvCaptured <> nil) and (not FDecl.IsAnonThunk) and
     ((FEnv = nil) or not FEnv.HasSymbol(EnvCleanupSymbol(FDecl))) then
    Unsupported('routine whose locals a closure captures');
  if (FDecl.EnvCaptured <> nil) and (FDecl.EnvCaptured.IndexOf('Self') >= 0) and
     ((FDecl.OwnerTypeName = '') or FDecl.IsStatic) and (not FDecl.IsAnonThunk) then
    Unsupported('routine whose closures use a Self it does not have');
  { a type of the routine's own that is only a name for values: nothing is
    emitted for it.  A class, a record or an interface has tables and
    routines of its own, and stays upstream's. }
  for I := 0 to Body.TypeDecls.Count - 1 do
    if (not (TTypeDecl(Body.TypeDecls.Items[I]).ResolvedDesc is TTypeDesc)) or
       (TTypeDesc(TTypeDecl(Body.TypeDecls.Items[I]).ResolvedDesc).Kind in
        [tyClass, tyInterface]) or
       { a record with nothing counted in it and no routines is its bytes }
       ((TTypeDesc(TTypeDecl(Body.TypeDecls.Items[I]).ResolvedDesc).Kind = tyRecord) and
        not IsPlainRecord(TTypeDesc(TTypeDecl(Body.TypeDecls.Items[I]).ResolvedDesc))) then
      Unsupported('routine with local types');

  Ret := mtVoid;
  RecRet := False;
  RecSret := False;
  IntfRet := False;
  ClosRet := False;
  SretReg := -1;
  if (FDecl.ResolvedReturnType <> nil) and (FDecl.ResolvedReturnType.Kind = tyRecord) then
  begin
    RecRet := True;
    RecSret := RecordResultBySret(FDecl.ResolvedReturnType);
    if not RecSret then
    begin
      RecordResultWords(FDecl.ResolvedReturnType, RLo, RHi);
      Ret := RecordResultType(RLo);
    end;
  end
  else if IsPlainStaticArray(FDecl.ResolvedReturnType) then
  begin
    { a fixed array comes back as a record does: in the caller's buffer }
    RecRet := True;
    RecSret := True;
  end
  else if IsIntf(FDecl.ResolvedReturnType) then
    IntfRet := True
  else if IsRefProc(FDecl.ResolvedReturnType) then
  begin
    { a closure goes back in the two result registers }
    ClosRet := True;
    Ret := mtI64;
  end
  else if FDecl.ResolvedReturnType <> nil then
    Ret := OwnedType(FDecl.ResolvedReturnType, 'result');
  FRecLive.Clear();
  FRecLate := '';
  FRecAll.Clear();
  FRecLog.Clear();
  FStmtHeld.Clear();
  if (FSection <> nil) and FSection.IsMain then
    FFunc := TMirFunction.Create(FSection.Name, mtI64)
  else if FSection <> nil then
    FFunc := TMirFunction.Create(FSection.Name, mtVoid)
  else
    FFunc := TMirFunction.Create(MirRoutineSymbol(FDecl), Ret);
  try
    B := TMirBuilder.Create(FFunc);
    if (FSection <> nil) and FSection.IsMain then
    begin
      FSection.Arg0 := B.AddParam(mtI64);
      FSection.Arg1 := B.AddParam(mtPtr);
    end;
    { a routine declared inside another: the places of the variables of
      that one it uses come ahead of everything, the buffer for a record
      result included, as upstream passes them }
    NCaps := 0;
    NCapVars := 0;
    if (FDecl.EnclosingDecl <> nil) and (not FDecl.IsAnonThunk) and (FDecl.CapturedVars <> nil) then
    begin
      NCaps := FDecl.CapturedVars.Count;
      if NCaps > 24 then
        Unsupported('nested routine that uses more than 24 variables of its parent');
      for I := 0 to NCaps - 1 do
        CapReg[I] := B.AddParam(mtPtr);
    end;
    { the caller's buffer for a record result comes first of the rest }
    if RecSret or IntfRet then
      SretReg := B.AddParam(mtPtr);
    { a static method has no receiver }
    if (FDecl.OwnerTypeName <> '') and (not FDecl.IsStatic) then
      FSelfReg := B.AddParam(mtPtr);    { borrowed: the caller keeps it alive }
    for I := 0 to FDecl.Params.Count - 1 do
    begin
      P := TMethodParam(FDecl.Params.Items[I]);
      if (P.IsVarParam or P.IsOutParam) and not P.IsOpenArray then
        AddVar(P.ParamName, B.AddParam(mtPtr), P.ResolvedType, True).RefParam := True
      else if IsMethodPtr(P.ResolvedType) or IsRefProc(P.ResolvedType) then
        { the address of the caller's two words }
        AddVar(P.ParamName, B.AddParam(mtPtr), P.ResolvedType, False)
      else if P.IsOpenArray then
      begin
        { where the elements start, and then the last index }
        V := AddVar(P.ParamName, B.AddParam(mtPtr), P.ResolvedType, False);
        V.High := B.AddParam(mtI64);
        V.IsOpen := True;
        V.IsConst := True;
      end
      else if IsIntf(P.ResolvedType) then
      begin
        { the object, and then the table of its methods }
        V := AddVar(P.ParamName, B.AddParam(mtPtr), P.ResolvedType, False);
        V.Itab := B.AddParam(mtPtr);
      end
      else if IsPlainStaticArray(P.ResolvedType) then
        { the address of the caller's array; copied below }
        AddVar(P.ParamName, B.AddParam(mtPtr), P.ResolvedType, False)
      else
        AddVar(P.ParamName, B.AddParam(ValueType(P.ResolvedType, 'parameter')),
          P.ResolvedType, False);
    end;
    Params := FVars.Count;
    if (Ret <> mtVoid) or RecRet or IntfRet then
      AddVar('Result', -1, FDecl.ResolvedReturnType, False);
    for I := 0 to Body.Decls.Count - 1 do
    begin
      D := TVarDecl(Body.Decls.Items[I]);
      if D.IsGlobal or D.IsThreadVar or (D.InitConst <> nil) or D.IsUnretained or
         (D.IsWeak and ((D.ResolvedType = nil) or (D.ResolvedType.Kind <> tyClass))) then
        Unsupported('local declaration that is not a plain variable');
      if (not IsPlainStaticArray(D.ResolvedType)) and (not IsIntf(D.ResolvedType)) and
         (not IsMethodPtr(D.ResolvedType)) and (not IsRefProc(D.ResolvedType)) and
         (CountedArrayFields(D.ResolvedType) = '') then
        OwnedType(D.ResolvedType, 'local');
      for J := 0 to D.Names.Count - 1 do
        AddVar(D.Names.Strings[J], -1, D.ResolvedType, False).Weak := D.IsWeak;
    end;
    { the managed slots, in the order the runtime releases them when an
      exception unwinds the frame: locals, parameters, Result }
    if (FDecl.EnvCaptured <> nil) and (not FDecl.IsAnonThunk) then
    begin
      { the environment, ahead of the locals as upstream has it }
      FEnvSlot := 'l.__envp';
      B.AddManagedSlot(FEnvSlot, akClass);
      { what the closures share lives there.  A local has no place in the
        frame at all; a parameter keeps its own, and is copied in. }
      for I := 0 to FDecl.EnvCaptured.Count - 1 do
      begin
        if SameText(FDecl.EnvCaptured.Strings[I], 'Self') then
          Continue;
        J := FVarNames.IndexOf(LowerCase(FDecl.EnvCaptured.Strings[I]));
        if (J < 0) or (FVarNames.Strings[J] = 'result') then
          Unsupported('closure that shares ' + FDecl.EnvCaptured.Strings[I]);
        V := TLocal(FVars.Items[J]);
        { a record with nothing counted in it lives there too, when it is
          a local: reached by its address as any record is }
        { or with what it counts, which the environment's cleanup walks;
          an interface is its two words there, a parameter's copied in }
        if V.ByRef or V.IsOpen or
           ((KindOf(V.Desc) = vkNone) and (not IsRefProc(V.Desc)) and (not IsMethodPtr(V.Desc)) and
            not ((J >= Params) and (V.Desc <> nil) and (V.Desc.Kind = tyStaticArray) and
                 IsPlainStaticArray(V.Desc)) and
            not ((J >= Params) and (V.Desc <> nil) and (V.Desc.Kind = tyRecord)) and
            not (IsIntf(V.Desc) and
                 ((J >= Params) or not TMethodParam(FDecl.Params.Items[J]).IsConstParam))) then
          Unsupported('closure that shares ' + FDecl.EnvCaptured.Strings[I]);
        if J >= Params then
          V.InEnv := True;
      end;
    end;
    if FDecl.IsAnonThunk and (FDecl.EnvCaptured <> nil) and (FDecl.EnvType <> nil) and
       (FDecl.EnvCaptured.IndexOf('Self') >= 0) and
       TRecordTypeDesc(FDecl.EnvType).FindField('Self').IsWeak then
      { a closure's [Weak Self]: the object, or nil, read on the way in and
        held by the frame for the call (upstream's FrameSlotInventory lists
        it here) }
      B.AddManagedSlot('l.__wself', akClass);
    if FDecl.BlockEnvTypes <> nil then
    begin
      { the environments of blocks, after the routine's as upstream has
        them; a variable one holds has no place in the frame }
      for I := 0 to FDecl.BlockEnvTypes.Count - 1 do
      begin
        if (FEnv = nil) or not FEnv.HasSymbol('_FieldCleanup_' +
             CodegenMangle(TRecordTypeDesc(FDecl.BlockEnvTypes.Items[I]).Name)) then
          Unsupported('routine whose locals a closure captures');
        B.AddManagedSlot('l.__envp_b' + IntToStr(I), akClass);
      end;
      if FDecl.BlockEnvCaptured <> nil then
        for I := 0 to FDecl.BlockEnvCaptured.Count - 1 do
        begin
          J := FVarNames.IndexOf(LowerCase(FDecl.BlockEnvCaptured.Strings[I]));
          if (J < Params) or (FVarNames.Strings[J] = 'result') then
            Unsupported('closure that shares ' + FDecl.BlockEnvCaptured.Strings[I]);
          V := TLocal(FVars.Items[J]);
          if V.ByRef or V.IsOpen or (KindOf(V.Desc) = vkNone) then
            Unsupported('closure that shares ' + FDecl.BlockEnvCaptured.Strings[I]);
          V.InEnv := True;
        end;
    end;
    for I := Params to FVars.Count - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if V.InEnv then
        Continue;
      if V.Weak then
      begin
        { a word the runtime clears: listed with the references, where it
          was declared, so that an exception passing through gives it back }
        B.AddManagedSlot('w.' + FVarNames.Strings[I], akWeak);
        Continue;
      end;
      { Result is the routine's result only where there is one: a procedure
        may name a local so }
      if IsManaged(V.Desc) and ((FVarNames.Strings[I] <> 'result') or
         not ((Ret <> mtVoid) or RecRet or IntfRet)) then
      begin
        V.Slot := 'l.' + FVarNames.Strings[I];
        B.AddManagedSlot(V.Slot, ArcKindOf(V.Desc));
      end;
    end;
    for I := 0 to Params - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if IsManaged(V.Desc) and (not V.ByRef) and
         (not TMethodParam(FDecl.Params.Items[I]).IsConstParam) then
      begin
        V.Slot := 'p.' + FVarNames.Strings[I];
        B.AddManagedSlot(V.Slot, ArcKindOf(V.Desc));
      end;
    end;
    if (Ret <> mtVoid) and IsManaged(FDecl.ResolvedReturnType) then
    begin
      FindVar('Result').Slot := 'result';
      B.AddManagedSlot('result', ArcKindOf(FDecl.ResolvedReturnType));
    end;

    { the parent's variables, each behind the address the caller hands
      over; they are neither parameters nor locals of this routine }
    Outer := FDecl.EnclosingDecl;
    for I := 0 to NCaps - 1 do
    begin
      CapV[I] := nil;
      CapTwice[I] := False;
      if SameText(FDecl.CapturedVars.Strings[I], 'Self') then
        Continue;
      CapDesc := nil;
      CapRef := False;
      CapConst := False;
      CapParam := False;
      { the variable is the nearest enclosing routine's that declares it:
        one further out reaches this routine through the places the ones
        between were handed and pass on }
      Outer := FDecl.EnclosingDecl;
      while Outer <> nil do
      begin
      for J := 0 to Outer.Params.Count - 1 do
        if SameText(TMethodParam(Outer.Params.Items[J]).ParamName, FDecl.CapturedVars.Strings[I]) then
        begin
          CapDesc := TMethodParam(Outer.Params.Items[J]).ResolvedType;
          CapRef := TMethodParam(Outer.Params.Items[J]).IsVarParam or
            TMethodParam(Outer.Params.Items[J]).IsOutParam;
          CapConst := TMethodParam(Outer.Params.Items[J]).IsConstParam;
          CapParam := True;
          if TMethodParam(Outer.Params.Items[J]).IsOpenArray then
            Unsupported('open array ' + FDecl.CapturedVars.Strings[I] + ' of the parent used by a nested routine');
        end;
      if (CapDesc = nil) and SameText(FDecl.CapturedVars.Strings[I], 'Result') then
        CapDesc := Outer.ResolvedReturnType;
      if (CapDesc = nil) and (Outer.Body <> nil) then
        for J := 0 to Outer.Body.Decls.Count - 1 do
          if (Outer.Body.Decls.Items[J] is TVarDecl) and
             (TVarDecl(Outer.Body.Decls.Items[J]).Names.IndexOf(FDecl.CapturedVars.Strings[I]) >= 0) then
            CapDesc := TVarDecl(Outer.Body.Decls.Items[J]).ResolvedType;
        if (CapDesc <> nil) or Outer.IsAnonThunk then
          Break;
        Outer := Outer.EnclosingDecl;
      end;
      { what the parent can hand over the address of (CaptureAddress): a
        word, a record, the two words of an interface }
      if (CapDesc <> nil) and (FindVar(FDecl.CapturedVars.Strings[I]) = nil) and
         ((IsRefProc(CapDesc) and CapParam and not CapRef) or
          (IsMethodPtr(CapDesc) and not CapRef)) then
      begin
        { the two words of a closure the parent was given, or of a
          'procedure of object': the parent hands over where its own copy
          of them is, and the variable is that address }
        CapV[I] := AddVar(FDecl.CapturedVars.Strings[I], CapReg[I], CapDesc, False);
        CapV[I].HasPlace := True;
        CapV[I].Place := CapReg[I];
        Inc(NCapVars);
        Continue;
      end;
      if (CapDesc = nil) or (FindVar(FDecl.CapturedVars.Strings[I]) <> nil) or
         ((KindOf(CapDesc) = vkNone) and (not IsManaged(CapDesc)) and
          (CapDesc.Kind <> tyRecord) and not IsIntf(CapDesc)) or
         (((CapDesc.Kind = tyRecord) or IsIntf(CapDesc)) and
          SameText(FDecl.CapturedVars.Strings[I], 'Result')) then
        Unsupported('variable ' + FDecl.CapturedVars.Strings[I] + ' of the parent used by a nested routine');
      { a record that is a parameter of the parent: the parent hands over
        the place that holds the record's address, whatever the mode }
      if (CapDesc.Kind = tyRecord) and CapParam then
        CapRef := True;
      CapV[I] := AddVar(FDecl.CapturedVars.Strings[I], CapReg[I], CapDesc, True);
      CapV[I].HasPlace := True;
      CapV[I].Place := CapReg[I];
      CapV[I].IsConst := CapConst;
      CapTwice[I] := CapRef;
      Inc(NCapVars);
    end;
    StartBlock('entry');
    for I := 0 to NCaps - 1 do
      if CapV[I] = nil then
      begin
        { Self: read once from the place the parent keeps it in }
        FSelfPlace := CapReg[I];
        FSelfReg := B.Load(mtPtr, B.R(CapReg[I], mtPtr));
      end
      else if CapTwice[I] then
        { a var or out parameter of the parent: the place holds the address }
        CapV[I].Reg := B.Load(mtPtr, B.R(CapReg[I], mtPtr));
    if FDecl.IsAnonThunk and (FDecl.EnvCaptured <> nil) then
    begin
      { a closure written in a method: Self is what the environment holds }
      V := FindVar('__env');
      if (V = nil) or V.ByRef or (V.Slot <> '') then
        Unsupported('closure without its environment');
      K := V.Reg;
      FEnvReg := K;
      if FDecl.EnvCaptured.IndexOf('Self') >= 0 then
      begin
        EnvA := B.Binary(moAdd, mtPtr, B.R(K, mtPtr),
          B.Imm(TRecordTypeDesc(FDecl.EnvType).FindField('Self').Offset, mtPtr));
        if TRecordTypeDesc(FDecl.EnvType).FindField('Self').IsWeak then
        begin
          { the environment's word is a weak reference: the runtime gives
            the object with a reference of this frame's, or nil }
          FWeakSelf := EnvA;
          FSelfReg := B.Call('_WeakLoad', mtPtr, [B.R(EnvA, mtPtr)]);
          B.Store(mtPtr, B.R(FSelfReg, mtPtr), B.R(B.SlotAddr('l.__wself'), mtPtr));
        end
        else
          FSelfReg := B.Load(mtPtr, B.R(EnvA, mtPtr));
      end;
      { what it shares with the routine it is written in: each a field of
        the environment, used where it is }
      EnvN := FDecl.EnvCaptured.Count;
      for I := 0 to EnvN - 1 do
      begin
        if SameText(FDecl.EnvCaptured.Strings[I], 'Self') then
          Continue;
        EnvA := B.Binary(moAdd, mtPtr, B.R(K, mtPtr),
          B.Imm(TRecordTypeDesc(FDecl.EnvType).FindField(FDecl.EnvCaptured.Strings[I]).Offset, mtPtr));
        V := AddVar(FDecl.EnvCaptured.Strings[I], EnvA,
          TRecordTypeDesc(FDecl.EnvType).FindField(FDecl.EnvCaptured.Strings[I]).TypeDesc, True);
        V.Weak := TRecordTypeDesc(FDecl.EnvType).FindField(FDecl.EnvCaptured.Strings[I]).IsWeak;
        if IsMethodPtr(V.Desc) then
          V.ByRef := False;
        if IsRefProc(V.Desc) then
          { a closure: the place owns the reference in its second word }
          V.Fields := MirArcKindName(akClass) + ' 8';
        if IsIntf(V.Desc) then
        begin
          { an interface: the place owns the reference in its first word }
          V.Fields := MirArcKindName(akClass) + ' 0';
          V.Shared := True;
        end;
        Inc(NCapVars);
      end;
    end;
    for I := 0 to Params - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if IsIntf(V.Desc) and TMethodParam(FDecl.Params.Items[I]).IsConstParam then
      begin
        { a const one: the two words in a block of the frame, the
          reference still the caller's }
        B.AddSlot('i.' + FVarNames.Strings[I], 16, 8);
        J := B.SlotAddr('i.' + FVarNames.Strings[I]);
        B.Store(mtPtr, B.R(V.Reg, mtPtr), B.R(J, mtPtr));
        B.Store(mtPtr, B.R(V.Itab, mtPtr),
          B.R(B.Binary(moAdd, mtPtr, B.R(J, mtPtr), B.Imm(8, mtPtr)), mtPtr));
        V.Reg := J;
        V.ByRef := True;
        V.IsConst := True;
        Continue;
      end;
      if IsIntf(V.Desc) then
      begin
        { the routine keeps the two words in a block of its own, and a
          reference to the object until it leaves, as upstream's does }
        V.Fields := MirArcKindName(akClass) + ' 0';
        B.AddRecordSlot('i.' + FVarNames.Strings[I], 16, V.Fields);
        J := B.SlotAddr('i.' + FVarNames.Strings[I]);
        B.Store(mtPtr, B.R(V.Reg, mtPtr), B.R(J, mtPtr));
        B.Store(mtPtr, B.R(V.Itab, mtPtr),
          B.R(B.Binary(moAdd, mtPtr, B.R(J, mtPtr), B.Imm(8, mtPtr)), mtPtr));
        B.Retain(akClass, B.R(V.Reg, mtPtr));
        V.Reg := J;
        V.ByRef := True;
        Continue;
      end;
      if (V.Desc <> nil) and (V.Desc.Kind = tyRecord) and (not V.ByRef) and
         not IsPlainRecord(V.Desc) then
      begin
        { by value or const, the routine works on a copy of its own: the
          caller may pass the same variable as an out parameter beside it
          (Back(L, L)).  The copy holds references of its own.  Upstream's
          copy of a const record holds none, and is left pointing at what
          the out parameter's assignment released (UPSTREAM.md) }
        V.Fields := RecordFields(V.Desc);
      end;
      if (IsMethodPtr(V.Desc) or IsRefProc(V.Desc)) and (not V.ByRef) then
      begin
        { the routine works on its own copy of the two words, as upstream's
          does; the variable is the copy's address.  A closure's copy owns
          nothing: the caller keeps the environment alive. }
        B.AddSlot('m.' + FVarNames.Strings[I], 16, 8);
        J := B.SlotAddr('m.' + FVarNames.Strings[I]);
        B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(V.Reg, mtPtr)), mtPtr), B.R(J, mtPtr));
        B.Store(mtPtr,
          B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr)), mtPtr),
          B.R(B.Binary(moAdd, mtPtr, B.R(J, mtPtr), B.Imm(8, mtPtr)), mtPtr));
        V.Reg := J;
      end
      else if (V.Desc <> nil) and (V.Desc.Kind = tyRecord) then
      begin
        { a record arrives as an address.  By value or const, the routine
          works on a copy of its own, as upstream's does; var and out work
          on the caller's. }
        if not V.ByRef then
        begin
          if V.Fields <> '' then
            B.AddRecordSlot('r.' + FVarNames.Strings[I],
              ((V.Desc.RawSize() + 7) div 8) * 8, V.Fields)
          else
            B.AddSlot('r.' + FVarNames.Strings[I], ((V.Desc.RawSize() + 7) div 8) * 8, 8);
          J := B.SlotAddr('r.' + FVarNames.Strings[I]);
          B.Call('memcpy', mtVoid, [B.R(J, mtPtr), B.R(V.Reg, mtPtr),
            B.Imm(V.Desc.RawSize(), mtI64)]);
          { the copy holds references of its own, released on the way out }
          if V.Fields <> '' then
            RetainFields(V.Fields, J);
          V.Reg := J;
          V.ByRef := True;
        end;
      end
      else if IsPlainStaticArray(V.Desc) and (not V.ByRef) then
      begin
        { a fixed array by value or const: the routine works on a copy of
          its own, as upstream's does }
        B.AddSlot('a.' + FVarNames.Strings[I], ((V.Desc.RawSize() + 7) div 8) * 8, 8);
        J := B.SlotAddr('a.' + FVarNames.Strings[I]);
        B.Call('memcpy', mtVoid, [B.R(J, mtPtr), B.R(V.Reg, mtPtr),
          B.Imm(V.Desc.RawSize(), mtI64)]);
        V.Reg := J;
        V.ByRef := True;
      end
      else if (V.Slot = '') and (not V.ByRef) and (V.Desc <> nil) and (V.Desc.Kind = tyDynArray) then
      begin
        { a const array is borrowed; it gets a place in the frame only so
          that its elements are reached the way every array's are }
        B.AddSlot('c.' + FVarNames.Strings[I], 8, 8);
        J := B.SlotAddr('c.' + FVarNames.Strings[I]);
        B.Store(mtPtr, B.R(V.Reg, mtPtr), B.R(J, mtPtr));
        V.Reg := J;
        V.ByRef := True;
        V.IsConst := True;
      end
      else if V.Slot <> '' then
      begin
        { a by-value reference is the routine's own from here on }
        B.Retain(ArcKindOf(V.Desc), B.R(V.Reg, mtPtr));
        B.Store(mtPtr, B.R(V.Reg, mtPtr), B.R(B.SlotAddr(V.Slot), mtPtr));
      end
      else if (not V.ByRef) and (KindOf(V.Desc) = vkInt) and (ByteSizeOf(V.Desc) < 8) then
        { an integer argument arrives with only its type's bits defined }
        B.CopyTo(V.Reg, mtI64, Narrow(B.R(V.Reg, mtI64), V.Desc));
    end;
    for I := Params to FVars.Count - NCapVars - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if V.InEnv then
        Continue;      { cleared with the environment, where it lives }
      if V.Weak then
      begin
        V.ByRef := True;
        V.Reg := B.SlotAddr('w.' + FVarNames.Strings[I]);
        Continue;
      end;
      if RecRet and (FVarNames.Strings[I] = 'result') then
      begin
        V.ByRef := True;
        if RecSret then
          { the caller's buffer, which the caller cleared }
          V.Reg := SretReg
        else
        begin
          { eight bytes of the frame, clear, that go back in the result
            register }
          B.AddSlot('r.result', FDecl.ResolvedReturnType.RawSize(), 8);
          V.Reg := B.SlotAddr('r.result');
          B.Store(mtI64, B.Imm(0, mtI64), B.R(V.Reg, mtPtr));
          if FDecl.ResolvedReturnType.RawSize() = 16 then
            B.Store(mtI64, B.Imm(0, mtI64),
              B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr));
        end;
        Continue;
      end;
      if IsMethodPtr(V.Desc) then
      begin
        { a 'procedure of object': two words of the frame, nil at the
          start, that own nothing }
        B.AddSlot('m.' + FVarNames.Strings[I], 16, 8);
        V.Reg := B.SlotAddr('m.' + FVarNames.Strings[I]);
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(V.Reg, mtPtr));
        B.Store(mtPtr, B.Imm(0, mtPtr),
          B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr));
        Continue;
      end;
      if IntfRet and (FVarNames.Strings[I] = 'result') then
      begin
        { the caller's two words, which the caller cleared and which this
          routine does not own }
        V.ByRef := True;
        V.Reg := SretReg;
        Continue;
      end;
      if IsRefProc(V.Desc) then
      begin
        { the two words of a closure: nil when the routine starts; the
          frame owns the reference to the environment in the second }
        V.Fields := MirArcKindName(akClass) + ' 8';
        { the result's reference goes to the caller when the routine
          returns; one that an exception leaves here is the frame's to give
          up, as any other closure's (upstream releases it on the unwind) }
        B.AddRecordSlot('k.' + FVarNames.Strings[I], 16, V.Fields);
        V.Reg := B.SlotAddr('k.' + FVarNames.Strings[I]);
        V.ByRef := True;
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(V.Reg, mtPtr));
        B.Store(mtPtr, B.Imm(0, mtPtr),
          B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr));
        Continue;
      end;
      if IsIntf(V.Desc) then
      begin
        { two words of the frame, nil when the routine starts; the frame
          owns the reference to the object they come to hold }
        V.Fields := MirArcKindName(akClass) + ' 0';
        B.AddRecordSlot('i.' + FVarNames.Strings[I], 16, V.Fields);
        V.Reg := B.SlotAddr('i.' + FVarNames.Strings[I]);
        V.ByRef := True;
        B.Store(mtPtr, B.Imm(0, mtPtr), B.R(V.Reg, mtPtr));
        B.Store(mtPtr, B.Imm(0, mtPtr),
          B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr));
        Continue;
      end;
      if (V.Desc <> nil) and (V.Desc.Kind = tyRecord) and not IsPlainRecord(V.Desc) then
      begin
        { as a plain one, and the frame owns what its fields come to hold }
        V.Fields := RecordFields(V.Desc);
        B.AddRecordSlot('r.' + FVarNames.Strings[I],
          ((V.Desc.RawSize() + 7) div 8) * 8, V.Fields);
        V.Reg := B.SlotAddr('r.' + FVarNames.Strings[I]);
        V.ByRef := True;
        B.Call('memset', mtVoid, [B.R(V.Reg, mtPtr), B.Imm(0, mtI64),
          B.Imm(V.Desc.RawSize(), mtI64)]);
      end
      else if CountedArrayFields(V.Desc) <> '' then
      begin
        { a fixed array of objects or strings: a block of the frame, nil
          throughout when the routine starts; the frame owns what its
          elements come to hold }
        V.Fields := CountedArrayFields(V.Desc);
        B.AddRecordSlot('r.' + FVarNames.Strings[I],
          ((V.Desc.RawSize() + 7) div 8) * 8, V.Fields);
        V.Reg := B.SlotAddr('r.' + FVarNames.Strings[I]);
        V.ByRef := True;
        B.Call('memset', mtVoid, [B.R(V.Reg, mtPtr), B.Imm(0, mtI64),
          B.Imm(V.Desc.RawSize(), mtI64)]);
      end
      else if IsPlainStaticArray(V.Desc) then
      begin
        { a fixed array of plain values: a block of the frame, zero when
          the routine starts, as upstream has it }
        B.AddSlot('r.' + FVarNames.Strings[I], ((V.Desc.RawSize() + 7) div 8) * 8, 8);
        V.Reg := B.SlotAddr('r.' + FVarNames.Strings[I]);
        V.ByRef := True;
        B.Call('memset', mtVoid, [B.R(V.Reg, mtPtr), B.Imm(0, mtI64),
          B.Imm(V.Desc.RawSize(), mtI64)]);
      end
      else if IsPlainRecord(V.Desc) then
      begin
        { a record local is a block of the frame, zero when the routine
          starts, reached through its address }
        B.AddSlot('r.' + FVarNames.Strings[I], ((V.Desc.RawSize() + 7) div 8) * 8, 8);
        V.Reg := B.SlotAddr('r.' + FVarNames.Strings[I]);
        V.ByRef := True;
        B.Call('memset', mtVoid, [B.R(V.Reg, mtPtr), B.Imm(0, mtI64),
          B.Imm(V.Desc.RawSize(), mtI64)]);
      end
      else if V.Slot = '' then
      begin
        T := ValueType(V.Desc, 'local');
        V.Reg := B.Copy(T, B.Imm(0, T));
      end;
    end;
    { a variable whose address a call takes lives in the frame, at its
      type's width, and is read and written through that address }
    if FAddrTaken <> nil then
      for I := 0 to FVars.Count - 1 do
      begin
        V := TLocal(FVars.Items[I]);
        if (V.Slot = '') and (not V.ByRef) and
           (FAddrTaken.IndexOf(FVarNames.Strings[I]) >= 0) then
        begin
          if (I < Params) and IsManaged(V.Desc) then
          begin
            { a const reference a nested routine reads: a place in the frame
              that owns nothing, and that nothing here may write }
            B.AddSlot('a.' + FVarNames.Strings[I], 8, 8);
            J := B.SlotAddr('a.' + FVarNames.Strings[I]);
            B.Store(mtPtr, B.R(V.Reg, mtPtr), B.R(J, mtPtr));
            V.Reg := J;
            V.ByRef := True;
            V.IsConst := True;
            Continue;
          end;
          B.AddSlot('a.' + FVarNames.Strings[I], 8, 8);
          T := ValueType(V.Desc, 'local');
          J := B.SlotAddr('a.' + FVarNames.Strings[I]);
          StoreAt(B.R(J, mtPtr), V.Desc, B.R(V.Reg, T), False, False, 'local');
          V.Reg := J;
          V.ByRef := True;
        end;
      end;
    if (FAddrTaken <> nil) and (FAddrTaken.IndexOf('self') >= 0) and (FWeakSelf >= 0) then
      Unsupported('[Weak Self] whose address is taken');
    if (FAddrTaken <> nil) and (FAddrTaken.IndexOf('self') >= 0) and (FSelfReg >= 0) then
    begin
      { Self, for the nested routines that use it }
      FSelfSlot := 'a.self';
      B.AddSlot(FSelfSlot, 8, 8);
      B.Store(mtPtr, B.R(FSelfReg, mtPtr), B.R(B.SlotAddr(FSelfSlot), mtPtr));
    end;
    if FEnvSlot <> '' then
    begin
      { the environment: made, kept by the frame, and given Self.  It
        takes a reference to Self, which its cleanup gives back, when a
        closure of the routine uses Self; otherwise upstream marks the
        field as not counted and neither side touches the count. }
      J := B.Call('_ClassAlloc', mtPtr, [B.Imm(TRecordTypeDesc(FDecl.EnvType).TotalSize(), mtI64),
        B.R(B.SymAddr(EnvCleanupSymbol(FDecl)), mtPtr)]);
      B.Store(mtPtr, B.R(J, mtPtr), B.R(B.SlotAddr(FEnvSlot), mtPtr));
      B.Retain(akClass, B.R(J, mtPtr));
      if (FEnv <> nil) and FEnv.WantVars then
        { for a debugger: where in the environment each shared variable is,
          kept in the frame as upstream keeps it }
        for DbgI := 0 to FDecl.EnvCaptured.Count - 1 do
          if not SameText(FDecl.EnvCaptured.Strings[DbgI], 'Self') then
          begin
            B.AddSlot('d.' + LowerCase(FDecl.EnvCaptured.Strings[DbgI]), 8, 8);
            B.Store(mtPtr,
              B.R(B.Binary(moAdd, mtPtr, B.R(J, mtPtr),
                B.Imm(TRecordTypeDesc(FDecl.EnvType).FindField(FDecl.EnvCaptured.Strings[DbgI]).Offset, mtPtr)), mtPtr),
              B.R(B.SlotAddr('d.' + LowerCase(FDecl.EnvCaptured.Strings[DbgI])), mtPtr));
          end;
      if FDecl.EnvCaptured.IndexOf('Self') >= 0 then
      begin
        if TRecordTypeDesc(FDecl.EnvType).FindField('Self').IsWeak then
          { [Weak Self]: no reference; the runtime is told of the place,
            which the environment's cleanup takes back (_WeakClear) }
          B.Call('_WeakAssign', mtVoid, [B.R(B.Binary(moAdd, mtPtr, B.R(J, mtPtr),
            B.Imm(TRecordTypeDesc(FDecl.EnvType).FindField('Self').Offset, mtPtr)), mtPtr),
            B.R(FSelfReg, mtPtr)])
        else
        begin
        B.Store(mtPtr, B.R(FSelfReg, mtPtr), B.R(B.Binary(moAdd, mtPtr, B.R(J, mtPtr),
          B.Imm(TRecordTypeDesc(FDecl.EnvType).FindField('Self').Offset, mtPtr)), mtPtr));
        if not TRecordTypeDesc(FDecl.EnvType).FindField('Self').IsUnretained then
          B.Retain(akClass, B.R(FSelfReg, mtPtr));
        end;
      end;
      { the variables the closures share: from here on each is the field
        of the environment that holds it.  A parameter's value is copied
        in, and the environment takes a reference of its own to what it
        holds, which its cleanup gives back; the parameter's own place in
        the frame stays as it was, under a name nothing looks up. }
      EnvN := FDecl.EnvCaptured.Count;
      for I := 0 to EnvN - 1 do
      begin
        if SameText(FDecl.EnvCaptured.Strings[I], 'Self') then
          Continue;
        K := FVarNames.IndexOf(LowerCase(FDecl.EnvCaptured.Strings[I]));
        V := TLocal(FVars.Items[K]);
        EnvA := B.Binary(moAdd, mtPtr, B.R(J, mtPtr),
          B.Imm(TRecordTypeDesc(FDecl.EnvType).FindField(FDecl.EnvCaptured.Strings[I]).Offset, mtPtr));
        if K >= Params then
        begin
          V.Reg := EnvA;
          V.ByRef := True;
          if IsMethodPtr(V.Desc) then
            { known by the address of its two words, as in the frame }
            V.ByRef := False;
          if IsRefProc(V.Desc) then
            { a closure: two words the environment clears with itself }
            V.Fields := MirArcKindName(akClass) + ' 8';
          if IsIntf(V.Desc) then
          begin
            V.Fields := MirArcKindName(akClass) + ' 0';
            V.Shared := True;
          end;
          Continue;
        end;
        if IsIntf(V.Desc) then
        begin
          { an interface: its two words copied in, and a reference to the
            object for the copy, as upstream has it }
          if (not V.ByRef) or (V.Fields = '') then
            Unsupported('closure that shares ' + FDecl.EnvCaptured.Strings[I]);
          DbgI := B.Load(mtPtr, B.R(V.Reg, mtPtr));
          B.Store(mtPtr, B.R(DbgI, mtPtr), B.R(EnvA, mtPtr));
          B.Store(mtPtr,
            B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr)), mtPtr),
            B.R(B.Binary(moAdd, mtPtr, B.R(EnvA, mtPtr), B.Imm(8, mtPtr)), mtPtr));
          B.Retain(akClass, B.R(DbgI, mtPtr));
          FVarNames.Strings[K] := '~' + FVarNames.Strings[K];
          EnvV := AddVar(FDecl.EnvCaptured.Strings[I], EnvA, V.Desc, True);
          EnvV.Fields := MirArcKindName(akClass) + ' 0';
          EnvV.Shared := True;
          Inc(NCapVars);
          Continue;
        end;
        if IsMethodPtr(V.Desc) then
        begin
          { a 'procedure of object': its two words copied in; they own
            nothing }
          B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(V.Reg, mtPtr)), mtPtr), B.R(EnvA, mtPtr));
          B.Store(mtPtr,
            B.R(B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr)), mtPtr),
            B.R(B.Binary(moAdd, mtPtr, B.R(EnvA, mtPtr), B.Imm(8, mtPtr)), mtPtr));
          FVarNames.Strings[K] := '~' + FVarNames.Strings[K];
          AddVar(FDecl.EnvCaptured.Strings[I], EnvA, V.Desc, False);
          Inc(NCapVars);
          Continue;
        end;
        if IsRefProc(V.Desc) then
        begin
          { a closure: its two words copied in, and a reference to its
            environment for the copy, as upstream has it }
          B.Store(mtPtr, B.R(B.Load(mtPtr, B.R(V.Reg, mtPtr)), mtPtr), B.R(EnvA, mtPtr));
          DbgI := B.Load(mtPtr, B.R(B.Binary(moAdd, mtPtr, B.R(V.Reg, mtPtr), B.Imm(8, mtPtr)), mtPtr));
          B.Store(mtPtr, B.R(DbgI, mtPtr),
            B.R(B.Binary(moAdd, mtPtr, B.R(EnvA, mtPtr), B.Imm(8, mtPtr)), mtPtr));
          B.Retain(akClass, B.R(DbgI, mtPtr));
        end
        else if IsManaged(V.Desc) then
        begin
          B.Store(mtPtr, ReadVar(V), B.R(EnvA, mtPtr));
          B.Retain(ArcKindOf(V.Desc), ReadVar(V));
        end
        else
          StoreAt(B.R(EnvA, mtPtr), V.Desc, ReadVar(V), False, False, 'shared parameter');
        FVarNames.Strings[K] := '~' + FVarNames.Strings[K];
        EnvV := AddVar(FDecl.EnvCaptured.Strings[I], EnvA, V.Desc, True);
        if IsRefProc(V.Desc) then
          EnvV.Fields := MirArcKindName(akClass) + ' 8';
        EnvV.IsConst := V.IsConst;
        Inc(NCapVars);
      end;
    end;
    if FDecl.BlockEnvCaptured <> nil then
      for I := 0 to FDecl.BlockEnvCaptured.Count - 1 do
      begin
        { where the variable is changes each time its block is entered:
          the statement that declares it says where }
        V := FindVar(FDecl.BlockEnvCaptured.Strings[I]);
        V.Reg := B.Copy(mtPtr, B.Imm(0, mtPtr));
        V.ByRef := True;
      end;
    if FSection <> nil then
      FSection.Before(B);
    B.ArmMark();
    LowerStmts(Body.Stmts);
    Jump('exit');
    StartBlock('exit');
    if FEnvSlot <> '' then
      B.Release(akClass, SlotValue(FEnvSlot));
    if FWeakSelf >= 0 then
      B.Release(akClass, SlotValue('l.__wself'));
    if FDecl.BlockEnvTypes <> nil then
      for I := 0 to FDecl.BlockEnvTypes.Count - 1 do
        B.Release(akClass, SlotValue('l.__envp_b' + IntToStr(I)));
    for I := Params to FVars.Count - NCapVars - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if (V.Slot <> '') and (V.Slot <> 'result') then
        B.Release(ArcKindOf(V.Desc), SlotValue(V.Slot));
      { a weak one in the frame: the runtime forgets the place }
      if V.Weak and not V.InEnv then
        B.Call('_WeakClear', mtVoid, [B.R(V.Reg, mtPtr)]);
      { what lives in the environment is given up with it }
      if (V.Fields <> '') and (not V.InEnv) and
         not (ClosRet and (FVarNames.Strings[I] = 'result')) then
        ReleaseFields(V.Fields, V.Reg);
    end;
    for I := 0 to Params - 1 do
    begin
      V := TLocal(FVars.Items[I]);
      if V.Slot <> '' then
        B.Release(ArcKindOf(V.Desc), SlotValue(V.Slot));
      if V.Fields <> '' then
        ReleaseFields(V.Fields, V.Reg);
    end;
    { what a statement that jumped away left in the blocks it filled }
    for I := 0 to FRecAll.Count - 1 do
      DropRecordTemp(FRecAll.Strings[I]);
    if ClosRet then
    begin
      if FindVar('Result').InEnv or not FindVar('Result').ByRef then
        Unsupported('closure result that a closure shares');
      K := B.Load(mtI64, B.R(FindVar('Result').Reg, mtPtr));
      EnvA := B.Load(mtI64, B.R(B.Binary(moAdd, mtPtr, B.R(FindVar('Result').Reg, mtPtr),
        B.Imm(8, mtPtr)), mtPtr));
      B.Ret2(B.R(K, mtI64), B.R(EnvA, mtI64));
    end
    else if RecRet and not RecSret then
    begin
      RWord := LoadRecordResult(FDecl.ResolvedReturnType, FindVar('Result').Reg, RWord2);
      if RWord2 <> nil then
        B.Ret2(RWord, RWord2)
      else
        B.Ret(Ret, RWord);
    end
    else if FSection <> nil then
    begin
      FSection.After(B);
      if FSection.IsMain then
        B.Ret(mtI64, B.Imm(0, mtI64))
      else
        B.RetVoid();
    end
    else if Ret = mtVoid then
      B.RetVoid()
    else
      B.Ret(Ret, ReadVar(FindVar('Result')));
    if (FEnv <> nil) and FEnv.WantVars then
      TellVars(Params);
    Result := FFunc;
  except
    FFunc.Free();
    raise;
  end;
end;

function LowerRoutine(ADecl: TMethodDecl; AEnv: TMirEnv): TMirFunction;
var
  L: TLowering;
  Taken: TStringList;
  Done: Boolean;
begin
  Result := nil;
  Taken := TStringList.Create();
  try
    repeat
      Done := True;
      L := TLowering.Create(ADecl);
      L.FEnv := AEnv;
      L.FAddrTaken := Taken;
      try
        try
          Result := L.Run();
        except
          on E: EMirAddressTaken do
            Done := False;
        end;
      finally
        L.Free();
      end;
    until Done;
  finally
    Taken.Free();
  end;
end;


function LowerSection(AStmts: TObjectList; ASection: TMirSection; AEnv: TMirEnv): TMirFunction;
var
  L: TLowering;
  Taken: TStringList;
  Done: Boolean;
  D: TMethodDecl;
begin
  Result := nil;
  { a routine with nothing of its own but the statements }
  D := TMethodDecl.Create();
  D.Name := ASection.Name;
  D.Body := TBlock.Create();
  if AStmts <> nil then
    D.Body.Stmts := AStmts;
  Taken := TStringList.Create();
  try
    repeat
      Done := True;
      ASection.HandlerGlobals.Clear();
      ASection.HandlerNames.Clear();
      L := TLowering.Create(D);
      L.FEnv := AEnv;
      L.FSection := ASection;
      L.FAddrTaken := Taken;
      try
        try
          Result := L.Run();
        except
          on E: EMirAddressTaken do
            Done := False;
        end;
      finally
        L.Free();
      end;
    until Done;
  finally
    Taken.Free();
  end;
end;

end.
