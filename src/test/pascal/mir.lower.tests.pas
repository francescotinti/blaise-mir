{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit Mir.Lower.Tests;

{ Lowering from analysed Pascal source to the IR, and the x86-64 emitter's
  output for it. }

interface

uses
  blaise.testing;

type
  TMirLowerTests = class(TTestCase)
  private
    function Lower(const ASource, ARoutine: string): string;
    function Refusal(const ASource, ARoutine: string): string;
  published
    procedure TestRecursiveFunction;
    procedure TestForLoopComparesBeforeStepping;
    procedure TestExitWithValueJumpsToTheSingleReturn;
    procedure TestBreakAndContinueTargetTheInnermostLoop;
    procedure TestProcedureCallAndVoidReturn;
    procedure TestByValueStringIsRetainedOnEntryAndReleasedOnExit;
    procedure TestCallResultPassedOnIsKeptInASlotAcrossTheCall;
    procedure TestStoringACallResultTakesOverItsReference;
    procedure TestStoringNilReleasesWithoutRetaining;
    procedure TestA32BitFloatIsConvertedAtItsEdges;
    procedure TestConstParameterIsAValue;
    procedure TestDivisionChecksTheDivisor;
    procedure TestDivisionByANonZeroConstantNeedsNoCheck;
    procedure TestNarrowIntegersAreReExtendedWhenStored;
    procedure TestComparisonWithA64BitOperandIsMadeAt64Bits;
    procedure TestComparisonOfNarrowOperandsIsUnsignedWhenEitherIs;
    procedure TestCaseTriesItsLabelsInOrder;
    procedure TestVarParameterIsReadAndWrittenAtItsWidth;
    procedure TestGlobalAssignmentIsRefused;
    procedure TestBooleanAndEvaluatesItsRightSideOnlyWhenNeeded;
    procedure TestFieldOfSelfIsLoadedAtItsWidth;
    procedure TestVirtualMethodIsCalledThroughTheVTable;
    procedure TestStoringAFieldRetainsTheNewValueAndReleasesTheOld;
    procedure TestStringLiteralIsAPooledImmortalString;
    procedure TestLiteralUpstreamDidNotPoolIsRefused;
    procedure TestIsAsksTheRuntime;
    procedure TestConstructorCallHoldsTheInstanceWhileTheBodyRuns;
    procedure TestRaiseOfABorrowedObjectRetainsIt;
    procedure TestConcatenationTakesTheFirstReferenceOnItsResult;
    procedure TestAVariablePassedByReferenceLivesInTheFrame;
    procedure TestFinallyBlockIsCopiedOnBothPaths;
    procedure TestGlobalIsReadAndWrittenAtItsLabel;
    procedure TestTemporariesOfFinishedStatementsShareASlot;
    procedure TestEmitterFramesEveryRegister;
    procedure TestEmitterReturnsEarlyWithoutAFrame;
    procedure TestThreadVariableIsReachedThroughTheThreadBlock;
    procedure TestFloatsTravelInTheFloatRegisters;
    procedure TestFloatComparisonIsFalseForANaN;
    procedure TestReleaseOfNilMakesNoCall;
    procedure TestInterfaceCallGoesThroughItsTable;
  end;

implementation

uses
  SysUtils, Classes, uLexer, uParser, uAST, uSemantic,
  mir.types, mir.instr, mir.build, mir.print, mir.verify, mir.lower.base, mir.lower, mir.emit.x86_64;

type
  { Keeps the analysed program alive while a test looks at it. }
  { A pool with the literals 'hello' and '', and the class TBox. }
  TTestEnv = class(TMirEnv)
  public
    function StringLabel(const AValue: string): string; override;
    function HasSymbol(const AName: string): Boolean; override;
    function GlobalLabel(const AName, ARoutine: string): string; override;
  end;

  TAnalysed = class
  public
    Lexer: TLexer;
    Parser: TParser;
    Prog: TProgram;
    Semantic: TSemanticAnalyser;
    constructor Create(const ASource: string);
    function Routine(const AName: string): TMethodDecl;
  end;

function TTestEnv.StringLabel(const AValue: string): string;
begin
  if AValue = 'hello' then
    Result := '__s7'
  else if AValue = '' then
    Result := '__s0'
  else
    Result := '';
end;

function TTestEnv.HasSymbol(const AName: string): Boolean;
begin
  Result := (AName = 'typeinfo_TBox') or (AName = 'vtable_TBox') or
    (AName = '_FieldCleanup_TBox');
end;

{ Only GKnown has a label that is certain. }
function TTestEnv.GlobalLabel(const AName, ARoutine: string): string;
begin
  if AName = 'GKnown' then
    Result := 'P_GKnown'
  else
    Result := '';
end;

constructor TAnalysed.Create(const ASource: string);
begin
  Lexer := TLexer.Create(ASource, 'test.pas');
  Parser := TParser.Create(Lexer);
  Prog := Parser.Parse();
  Semantic := TSemanticAnalyser.Create();
  Semantic.Analyse(Prog);
end;

function TAnalysed.Routine(const AName: string): TMethodDecl;
var
  I, J: Int;
  C: TClassTypeDef;
begin
  for I := 0 to Prog.Block.ProcDecls.Count - 1 do
    if SameText(TMethodDecl(Prog.Block.ProcDecls.Items[I]).Name, AName) then
      Exit(TMethodDecl(Prog.Block.ProcDecls.Items[I]));
  { a method, named Class.Method }
  for I := 0 to Prog.Block.TypeDecls.Count - 1 do
    if TTypeDecl(Prog.Block.TypeDecls.Items[I]).Def is TClassTypeDef then
    begin
      C := TClassTypeDef(TTypeDecl(Prog.Block.TypeDecls.Items[I]).Def);
      for J := 0 to C.Methods.Count - 1 do
        if SameText(TTypeDecl(Prog.Block.TypeDecls.Items[I]).Name + '.' +
           TMethodDecl(C.Methods.Items[J]).Name, AName) then
          Exit(TMethodDecl(C.Methods.Items[J]));
    end;
  raise Exception.Create('no routine ' + AName + ' in the test source');
end;

function TMirLowerTests.Lower(const ASource, ARoutine: string): string;
var
  A: TAnalysed;
  F: TMirFunction;
  E: TStringList;
  Env: TTestEnv;
begin
  A := TAnalysed.Create(ASource);
  Env := TTestEnv.Create();
  F := LowerRoutine(A.Routine(ARoutine), Env);
  Env.Free();
  E := TStringList.Create();
  MirVerifyFunction(F, E);
  AssertEquals('the lowered function verifies', '', Trim(E.Text));
  Result := Trim(MirFunctionText(F));
  E.Free();
  F.Free();
end;

function TMirLowerTests.Refusal(const ASource, ARoutine: string): string;
var
  A: TAnalysed;
  Env: TTestEnv;
begin
  Result := '';
  A := TAnalysed.Create(ASource);
  Env := TTestEnv.Create();
  try
    LowerRoutine(A.Routine(ARoutine), Env).Free();
  except
    on E: EMirUnsupported do
      Result := E.Message;
  end;
  Env.Free();
end;

procedure TMirLowerTests.TestRecursiveFunction;
begin
  AssertEquals(Trim('''
    func @Fib(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = icmp slt i64 %0, 2
      condbr %2, then1, else3
    then1:
      %1 = copy i64 %0
      br endif2
    else3:
      %3 = sub i64 %0, 1
      %4 = call i64 @Fib(i64 %3)
      %5 = sub i64 %0, 2
      %6 = call i64 @Fib(i64 %5)
      %7 = add i64 %4, %6
      %1 = copy i64 %7
      br endif2
    endif2:
      br exit
    exit:
      ret i64 %1
    }
    '''), Lower('''
    program P;
    function Fib(N: Int): Int;
    begin
      if N < 2 then
        Result := N
      else
        Result := Fib(N - 1) + Fib(N - 2);
    end;
    begin
    end.
    ''', 'Fib'));
end;

procedure TMirLowerTests.TestForLoopComparesBeforeStepping;
begin
  AssertEquals(Trim('''
    func @Sum(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = copy i64 0
      %2 = copy i64 1
      %3 = copy i64 %0
      %4 = icmp sle i64 %2, %3
      condbr %4, body1, done5
    body1:
      %5 = add i64 %1, %2
      %1 = copy i64 %5
      br next2
    next2:
      %6 = icmp eq i64 %2, %3
      condbr %6, last4, step3
    step3:
      %7 = add i64 %2, 1
      %2 = copy i64 %7
      br body1
    last4:
      %8 = add i64 %2, 1
      %2 = copy i64 %8
      br done5
    done5:
      br exit
    exit:
      ret i64 %1
    }
    '''), Lower('''
    program P;
    function Sum(N: Int): Int;
    var
      I: Int;
    begin
      for I := 1 to N do
        Result := Result + I;
    end;
    begin
    end.
    ''', 'Sum'));
end;

procedure TMirLowerTests.TestExitWithValueJumpsToTheSingleReturn;
begin
  AssertEquals(Trim('''
    func @Pick(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = icmp sgt i64 %0, 0
      condbr %2, then1, endif2
    then1:
      %1 = copy i64 7
      br exit
    dead3:
      br endif2
    endif2:
      %3 = sub i64 0, %0
      %1 = copy i64 %3
      br exit
    exit:
      ret i64 %1
    }
    '''), Lower('''
    program P;
    function Pick(N: Int): Int;
    begin
      if N > 0 then
        Exit(7);
      Result := -N;
    end;
    begin
    end.
    ''', 'Pick'));
end;

procedure TMirLowerTests.TestBreakAndContinueTargetTheInnermostLoop;
var
  Ir: string;
begin
  Ir := Lower('''
    program P;
    function F(N: Int): Int;
    begin
      while N > 0 do
      begin
        N := N - 1;
        if N = 5 then
          Continue;
        if N = 2 then
          Break;
        Result := Result + N;
      end;
    end;
    begin
    end.
    ''', 'F');
  AssertContains('Continue returns to the loop head', 'br while1', Ir);
  AssertContains('Break leaves through the loop exit', 'br done3', Ir);
end;

procedure TMirLowerTests.TestProcedureCallAndVoidReturn;
begin
  AssertEquals(Trim('''
    func @Twice(%0: i64): void {
    entry:
      call void @Note(i64 %0)
      %1 = add i64 %0, 1
      call void @Note(i64 %1)
      br exit
    exit:
      ret void
    }
    '''), Lower('''
    program P;
    procedure Note(N: Int);
    begin
    end;
    procedure Twice(N: Int);
    begin
      Note(N);
      Note(N + 1);
    end;
    begin
    end.
    ''', 'Twice'));
end;

procedure TMirLowerTests.TestByValueStringIsRetainedOnEntryAndReleasedOnExit;
begin
  AssertEquals(Trim('''
    func @Keep(%0: ptr): void {
      slot $l.l 8 8 managed string
      slot $p.s 8 8 managed string
    entry:
      retain string %0
      %1 = slotaddr $p.s
      store ptr %0, %1
      %2 = slotaddr $p.s
      %3 = load ptr, %2
      %4 = slotaddr $l.l
      retain string %3
      %5 = load ptr, %4
      store ptr %3, %4
      release string %5
      br exit
    exit:
      %6 = slotaddr $l.l
      %7 = load ptr, %6
      release string %7
      %8 = slotaddr $p.s
      %9 = load ptr, %8
      release string %9
      ret void
    }
    '''), Lower('''
    program P;
    type
      TNode = class
      end;
    function MakeN(T: Int): TNode;
    begin
      Result := nil;
    end;
    procedure TakeN(const N: TNode);
    begin
    end;
    procedure Keep(S: string);
    var
      L: string;
    begin
      L := S;
    end;
    begin
    end.
    ''', 'Keep'));
end;

procedure TMirLowerTests.TestCallResultPassedOnIsKeptInASlotAcrossTheCall;
begin
  AssertEquals(Trim('''
    func @Hand(%0: i64): void {
      slot $tmp1 8 8 managed class
    entry:
      %1 = call ptr @MakeN(i64 %0)
      %2 = slotaddr $tmp1
      store ptr %1, %2
      call void @TakeN(ptr %1)
      %3 = slotaddr $tmp1
      %4 = load ptr, %3
      store ptr 0, %3
      release class %4
      br exit
    exit:
      ret void
    }
    '''), Lower('''
    program P;
    type
      TNode = class
      end;
    function MakeN(T: Int): TNode;
    begin
      Result := nil;
    end;
    procedure TakeN(const N: TNode);
    begin
    end;
    procedure Hand(F: Int);
    begin
      TakeN(MakeN(F));
    end;
    begin
    end.
    ''', 'Hand'));
end;

procedure TMirLowerTests.TestStoringACallResultTakesOverItsReference;
begin
  AssertEquals(Trim('''
    func @Fresh(%0: i64): ptr {
      slot $result 8 8 managed class
    entry:
      %1 = call ptr @MakeN(i64 %0)
      %2 = slotaddr $result
      %3 = load ptr, %2
      store ptr %1, %2
      release class %3
      br exit
    exit:
      %4 = slotaddr $result
      %5 = load ptr, %4
      ret ptr %5
    }
    '''), Lower('''
    program P;
    type
      TNode = class
      end;
    function MakeN(T: Int): TNode;
    begin
      Result := nil;
    end;
    procedure TakeN(const N: TNode);
    begin
    end;
    function Fresh(F: Int): TNode;
    begin
      Result := MakeN(F);
    end;
    begin
    end.
    ''', 'Fresh'));
end;

procedure TMirLowerTests.TestStoringNilReleasesWithoutRetaining;
begin
  AssertEquals(Trim('''
    func @Clear(%0: ptr): void {
    entry:
      %1 = load ptr, %0
      store ptr 0, %0
      release class %1
      br exit
    exit:
      ret void
    }
    '''), Lower('''
    program P;
    type
      TNode = class
      end;
    function MakeN(T: Int): TNode;
    begin
      Result := nil;
    end;
    procedure TakeN(const N: TNode);
    begin
    end;
    procedure Clear(var N: TNode);
    begin
      N := nil;
    end;
    begin
    end.
    ''', 'Clear'));
end;

procedure TMirLowerTests.TestA32BitFloatIsConvertedAtItsEdges;
begin
  { a 32-bit float is held as it is; the cast narrows a 64-bit value to it
    and reading it where 64 bits are wanted widens it }
  AssertEquals(Trim('''
    func @Narrow(%0: f64): f64 {
    entry:
      %1 = copy f64 0
      %2 = copy f32 0
      %3 = fptrunc f64 %0 to f32
      %2 = copy f32 %3
      %4 = fpext f32 %2 to f64
      %1 = copy f64 %4
      br exit
    exit:
      ret f64 %1
    }
    '''), Lower('''
    program P;
    function Narrow(D: Float64): Float64;
    var
      F: Float32;
    begin
      F := Float32(D);
      Result := F;
    end;
    begin
    end.
    ''', 'Narrow'));
end;

procedure TMirLowerTests.TestConstParameterIsAValue;
begin
  AssertEquals(Trim('''
    func @Same(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %1 = copy i64 %0
      br exit
    exit:
      ret i64 %1
    }
    '''), Lower('''
    program P;
    function Same(const N: Int): Int;
    begin
      Result := N;
    end;
    begin
    end.
    ''', 'Same'));
end;

procedure TMirLowerTests.TestDivisionChecksTheDivisor;
begin
  AssertEquals(Trim('''
    func @Quot(%0: i64, %1: i64): i64 {
    entry:
      %2 = copy i64 0
      %3 = icmp ne i64 %1, 0
      condbr %3, divok1, divzero2
    divzero2:
      call void @_DivByZero()
      unreachable
    divok1:
      %4 = sdiv i64 %0, %1
      %2 = copy i64 %4
      br exit
    exit:
      ret i64 %2
    }
    '''), Lower('''
    program P;
    function Quot(A, B: Int): Int;
    begin
      Result := A div B;
    end;
    begin
    end.
    ''', 'Quot'));
end;

procedure TMirLowerTests.TestDivisionByANonZeroConstantNeedsNoCheck;
begin
  AssertEquals(Trim('''
    func @Half(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = sdiv i64 %0, 2
      %1 = copy i64 %2
      br exit
    exit:
      ret i64 %1
    }
    '''), Lower('''
    program P;
    function Half(N: Int): Int;
    begin
      Result := N div 2;
    end;
    begin
    end.
    ''', 'Half'));
end;

procedure TMirLowerTests.TestNarrowIntegersAreReExtendedWhenStored;
begin
  AssertEquals(Trim('''
    func @Add32(%0: i64, %1: i64): i64 {
    entry:
      %2 = trunc i64 %0 to i32
      %3 = sext i32 %2 to i64
      %0 = copy i64 %3
      %4 = trunc i64 %1 to i32
      %5 = sext i32 %4 to i64
      %1 = copy i64 %5
      %6 = copy i64 0
      %7 = add i64 %0, %1
      %8 = trunc i64 %7 to i32
      %9 = sext i32 %8 to i64
      %6 = copy i64 %9
      br exit
    exit:
      ret i64 %6
    }
    '''), Lower('''
    program P;
    function Add32(A, B: Int32): Int32;
    begin
      Result := A + B;
    end;
    begin
    end.
    ''', 'Add32'));
end;

procedure TMirLowerTests.TestComparisonWithA64BitOperandIsMadeAt64Bits;
begin
  AssertEquals(Trim('''
    func @Less(%0: i64, %1: i64): i8 {
    entry:
      %2 = trunc i64 %0 to i32
      %3 = sext i32 %2 to i64
      %0 = copy i64 %3
      %4 = copy i8 0
      %5 = trunc i64 %0 to i32
      %6 = sext i32 %5 to i64
      %7 = icmp slt i64 %6, %1
      %4 = copy i8 %7
      br exit
    exit:
      ret i8 %4
    }
    '''), Lower('''
    program P;
    function Less(A: Int32; B: Int64): Boolean;
    begin
      Result := A < B;
    end;
    begin
    end.
    ''', 'Less'));
end;

procedure TMirLowerTests.TestComparisonOfNarrowOperandsIsUnsignedWhenEitherIs;
begin
  AssertEquals(Trim('''
    func @Less32(%0: i64, %1: i64): i8 {
    entry:
      %2 = trunc i64 %0 to i32
      %3 = sext i32 %2 to i64
      %0 = copy i64 %3
      %4 = trunc i64 %1 to i32
      %5 = zext i32 %4 to i64
      %1 = copy i64 %5
      %6 = copy i8 0
      %7 = trunc i64 %0 to i32
      %8 = trunc i64 %1 to i32
      %9 = icmp ult i32 %7, %8
      %6 = copy i8 %9
      br exit
    exit:
      ret i8 %6
    }
    '''), Lower('''
    program P;
    function Less32(A: Int32; B: UInt32): Boolean;
    begin
      Result := A < B;
    end;
    begin
    end.
    ''', 'Less32'));
end;

procedure TMirLowerTests.TestCaseTriesItsLabelsInOrder;
begin
  AssertEquals(Trim('''
    func @Pick(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = trunc i64 %0 to i32
      %3 = icmp eq i32 %2, 1
      condbr %3, case3, casenext5
    casenext5:
      %4 = icmp slt i32 %2, 5
      condbr %4, casenext6, caselow7
    caselow7:
      %5 = icmp sgt i32 %2, 7
      condbr %5, casenext6, case4
    casenext6:
      br caseelse1
    case3:
      %1 = copy i64 10
      br caseend2
    case4:
      %1 = copy i64 20
      br caseend2
    caseelse1:
      br caseend2
    caseend2:
      br exit
    exit:
      ret i64 %1
    }
    '''), Lower('''
    program P;
    function Pick(N: Int): Int;
    begin
      case N of
        1: Result := 10;
        5..7: Result := 20;
      end;
    end;
    begin
    end.
    ''', 'Pick'));
end;

procedure TMirLowerTests.TestVarParameterIsReadAndWrittenAtItsWidth;
begin
  AssertEquals(Trim('''
    func @Bump(%0: ptr): void {
    entry:
      %1 = load i32, %0
      %2 = sext i32 %1 to i64
      %3 = add i64 %2, 1
      %4 = trunc i64 %3 to i32
      store i32 %4, %0
      br exit
    exit:
      ret void
    }
    '''), Lower('''
    program P;
    procedure Bump(var X: Int32);
    begin
      X := X + 1;
    end;
    begin
    end.
    ''', 'Bump'));
end;

procedure TMirLowerTests.TestGlobalIsReadAndWrittenAtItsLabel;
var
  Text: string;
begin
  Text := Lower('''
    program P;
    var
      GKnown: Int16;
    function Bump(N: Int): Int;
    begin
      GKnown := N;
      Result := GKnown;
    end;
    begin
    end.
    ''', 'Bump');
  AssertTrue('the label is the one the environment gave: ' + Text,
    Pos('symaddr @P_GKnown', Text) >= 0);
  AssertTrue('stored at the variable''s width: ' + Text, Pos('store i16', Text) >= 0);
  AssertTrue('read back at that width: ' + Text, Pos('load i16', Text) >= 0);
end;

procedure TMirLowerTests.TestTemporariesOfFinishedStatementsShareASlot;
var
  Text: string;
begin
  { each statement holds the string a call returned until it ends; the
    next statement's takes the same slot }
  Text := Lower('''
    program P;
    function Name(N: Int): string;
    begin
      Result := 'hello';
    end;
    function Total(N: Int): Int;
    begin
      Result := Length(Name(1));
      Result := Result + Length(Name(2));
      Result := Result + Length(Name(3));
    end;
    begin
    end.
    ''', 'Total');
  AssertTrue('one temporary: ' + Text, Pos('slot $tmp1 ', Text) >= 0);
  AssertTrue('and no second: ' + Text, Pos('slot $tmp2 ', Text) < 0);
end;

procedure TMirLowerTests.TestGlobalAssignmentIsRefused;
begin
  AssertEquals('global variable G whose label is not certain', Refusal('''
    program P;
    var
      G: Int;
    procedure Bump(N: Int);
    begin
      G := N;
    end;
    begin
    end.
    ''', 'Bump'));
end;

procedure TMirLowerTests.TestBooleanAndEvaluatesItsRightSideOnlyWhenNeeded;
begin
  AssertEquals(Trim('''
    func @Both(%0: i64): i8 {
    entry:
      %1 = copy i8 0
      %2 = icmp sgt i64 %0, 0
      %3 = copy i8 %2
      condbr %3, rhs1, sc2
    rhs1:
      %4 = call i8 @Odd1(i64 %0)
      %3 = copy i8 %4
      br sc2
    sc2:
      %1 = copy i8 %3
      br exit
    exit:
      ret i8 %1
    }
    '''), Lower('''
    program P;
    function Odd1(N: Int): Boolean;
    begin
      Result := (N and 1) = 1;
    end;
    function Both(N: Int): Boolean;
    begin
      Result := (N > 0) and Odd1(N);
    end;
    begin
    end.
    ''', 'Both'));
end;

const
  BOX_SOURCE = '''
    program P;
    type
      TBox = class
      private
        FSize: Int32;
        FNext: TBox;
      public
        function Size: Int; virtual;
        function NextSize: Int;
        procedure Link(ANext: TBox);
      end;
    function TBox.Size: Int;
    begin
      Result := FSize;
    end;
    function TBox.NextSize: Int;
    begin
      Result := FNext.Size();
    end;
    procedure TBox.Link(ANext: TBox);
    begin
      FNext := ANext;
    end;
    function Tail(B: TBox): TBox;
    begin
      Result := B.FNext;
    end;
    begin
    end.
    ''';

procedure TMirLowerTests.TestFieldOfSelfIsLoadedAtItsWidth;
begin
  AssertEquals(Trim('''
    func @TBox_Size(%0: ptr): i64 {
    entry:
      %1 = copy i64 0
      %2 = add ptr %0, 8
      %3 = load i32, %2
      %4 = sext i32 %3 to i64
      %1 = copy i64 %4
      br exit
    exit:
      ret i64 %1
    }
    '''), Lower(BOX_SOURCE, 'TBox.Size'));
end;

procedure TMirLowerTests.TestVirtualMethodIsCalledThroughTheVTable;
begin
  AssertEquals(Trim('''
    func @TBox_NextSize(%0: ptr): i64 {
      slot $tmp1 8 8 managed class
    entry:
      %1 = copy i64 0
      %2 = add ptr %0, 16
      %3 = load ptr, %2
      retain class %3
      %4 = slotaddr $tmp1
      store ptr %3, %4
      %5 = load ptr, %3
      %6 = add ptr %5, 32
      %7 = load ptr, %6
      %8 = calli i64 %7(ptr %3)
      %1 = copy i64 %8
      %9 = slotaddr $tmp1
      %10 = load ptr, %9
      store ptr 0, %9
      release class %10
      br exit
    exit:
      ret i64 %1
    }
    '''), Lower(BOX_SOURCE, 'TBox.NextSize'));
end;

procedure TMirLowerTests.TestStoringAFieldRetainsTheNewValueAndReleasesTheOld;
begin
  AssertEquals(Trim('''
    func @TBox_Link(%0: ptr, %1: ptr): void {
      slot $p.anext 8 8 managed class
    entry:
      retain class %1
      %2 = slotaddr $p.anext
      store ptr %1, %2
      %3 = slotaddr $p.anext
      %4 = load ptr, %3
      %5 = add ptr %0, 16
      retain class %4
      %6 = load ptr, %5
      store ptr %4, %5
      release class %6
      br exit
    exit:
      %7 = slotaddr $p.anext
      %8 = load ptr, %7
      release class %8
      ret void
    }
    '''), Lower(BOX_SOURCE, 'TBox.Link'));
end;

const
  STR_SOURCE = '''
    program P;
    type
      TBox = class
      end;
    function IsHello(const S: string): Boolean;
    begin
      Result := S <> 'hello';
    end;
    function Other(const S: string): Boolean;
    begin
      Result := S = 'not pooled';
    end;
    function IsBox(O: TObject): Boolean;
    begin
      Result := O is TBox;
    end;
    begin
    end.
    ''';

procedure TMirLowerTests.TestStringLiteralIsAPooledImmortalString;
begin
  AssertEquals(Trim('''
    func @IsHello(%0: ptr): i8 {
    entry:
      %1 = copy i8 0
      %2 = symaddr @__s7
      %3 = add ptr %2, 24
      %4 = call i8 @_StringEquals(ptr %0, ptr %3)
      %5 = xor i8 %4, 1
      %1 = copy i8 %5
      br exit
    exit:
      ret i8 %1
    }
    '''), Lower(STR_SOURCE, 'IsHello'));
end;

procedure TMirLowerTests.TestLiteralUpstreamDidNotPoolIsRefused;
begin
  AssertEquals('string literal upstream did not pool', Refusal(STR_SOURCE, 'Other'));
end;

procedure TMirLowerTests.TestIsAsksTheRuntime;
begin
  AssertContains('%5 = symaddr @typeinfo_TBox', Lower(STR_SOURCE, 'IsBox'));
  AssertContains('%6 = call i8 @_IsInstance(ptr %4, ptr %5)', Lower(STR_SOURCE, 'IsBox'));
end;

const
  CTOR_SOURCE = '''
    program P;
    type
      TBox = class
      public
        FSize: Int;
        constructor Create(ASize: Int);
        function Size: Int; virtual;
      end;
    constructor TBox.Create(ASize: Int);
    begin
      FSize := ASize;
    end;
    function TBox.Size: Int;
    begin
      Result := FSize;
    end;
    function Make(N: Int): TBox;
    begin
      Result := TBox.Create(N);
    end;
    procedure Fail(B: TBox);
    begin
      raise B;
    end;
    begin
    end.
    ''';

procedure TMirLowerTests.TestConstructorCallHoldsTheInstanceWhileTheBodyRuns;
begin
  AssertEquals(Trim('''
    func @Make(%0: i64): ptr {
      slot $tmp1 8 8 managed class
      slot $result 8 8 managed class
    entry:
      %1 = slotaddr $tmp1
      store ptr 0, %1
      %2 = symaddr @_FieldCleanup_TBox
      %3 = call ptr @_ClassAlloc(i64 16, ptr %2)
      %4 = symaddr @vtable_TBox
      store ptr %4, %3
      retain class %3
      %5 = slotaddr $tmp1
      store ptr %3, %5
      call void @TBox_Create(ptr %3, i64 %0)
      %6 = slotaddr $tmp1
      store ptr 0, %6
      %7 = slotaddr $result
      %8 = load ptr, %7
      store ptr %3, %7
      release class %8
      br exit
    exit:
      %9 = slotaddr $result
      %10 = load ptr, %9
      ret ptr %10
    }
    '''), Lower(CTOR_SOURCE, 'Make'));
end;

procedure TMirLowerTests.TestRaiseOfABorrowedObjectRetainsIt;
var
  T: string;
begin
  T := Lower(CTOR_SOURCE, 'Fail');
  AssertContains('retain class %3', T);
  AssertContains('call void @_Raise(ptr %3)', T);
end;

procedure TMirLowerTests.TestConcatenationTakesTheFirstReferenceOnItsResult;
begin
  AssertEquals(Trim('''
    func @Join(%0: ptr, %1: ptr): ptr {
      slot $result 8 8 managed string
    entry:
      %2 = call ptr @_StringConcat(ptr %0, ptr %1)
      retain string %2
      %3 = slotaddr $result
      %4 = load ptr, %3
      store ptr %2, %3
      release string %4
      br exit
    exit:
      %5 = slotaddr $result
      %6 = load ptr, %5
      ret ptr %6
    }
    '''), Lower('''
    program P;
    function Join(const A, B: string): string;
    begin
      Result := A + B;
    end;
    begin
    end.
    ''', 'Join'));
end;

procedure TMirLowerTests.TestAVariablePassedByReferenceLivesInTheFrame;
begin
  AssertEquals(Trim('''
    func @Use(): i64 {
      slot $a.l 8 8
    entry:
      %0 = copy i64 0
      %1 = copy i64 0
      %2 = slotaddr $a.l
      %3 = trunc i64 %1 to i32
      store i32 %3, %2
      call void @SetI(ptr %2)
      %4 = load i32, %2
      %5 = sext i32 %4 to i64
      %0 = copy i64 %5
      br exit
    exit:
      ret i64 %0
    }
    '''), Lower('''
    program P;
    procedure SetI(var X: Int32);
    begin
      X := 5;
    end;
    function Use: Int;
    var
      L: Int32;
    begin
      SetI(L);
      Result := L;
    end;
    begin
    end.
    ''', 'Use'));
end;

procedure TMirLowerTests.TestFinallyBlockIsCopiedOnBothPaths;
begin
  AssertEquals(Trim('''
    func @Guard(%0: i64): i64 {
      slot $exc1 512 16
    entry:
      %1 = copy i64 0
      try $exc1, try2, caught3
    try2:
      call void @Work(i64 %0)
      call void @_PopExcFrame()
      %1 = copy i64 3
      br endtry1
    caught3:
      %2 = call ptr @_CurrentException()
      call void @_PopExcFrame()
      %1 = copy i64 3
      call void @_Reraise(ptr %2)
      br endtry1
    endtry1:
      br exit
    exit:
      ret i64 %1
    }
    '''), Lower('''
    program P;
    procedure Work(N: Int);
    begin
    end;
    function Guard(N: Int): Int;
    begin
      try
        Work(N);
      finally
        Result := 3;
      end;
    end;
    begin
    end.
    ''', 'Guard'));
end;

procedure TMirLowerTests.TestEmitterFramesEveryRegister;
var
  A: TAnalysed;
  F: TMirFunction;
  L: TStringList;
  T: string;
begin
  A := TAnalysed.Create('''
    program P;
    function Add3(A, B: Int): Int;
    begin
      Result := A + B + 3;
    end;
    begin
    end.
    ''');
  F := LowerRoutine(A.Routine('Add3'));
  L := TStringList.Create();
  EmitX86_64(F, 4, L);
  T := L.Text;
  { three registers have a place.  The routine calls nothing, so two of
    them take the registers a call does not preserve, with nothing to save:
    Result and the first parameter.  The other parameter is in the frame: 8
    bytes, rounded up to keep the stack 16-byte aligned.  The two
    temporaries are read by the instruction after the one that makes them. }
  AssertContains('subq $16, %rsp', T);
  AssertContains('movq %rdi, %r11', T);
  AssertContains('movq %rsi, -8(%rbp)', T);
  AssertFalse('a saved register', Pos('%rbx', T) >= 0);
  AssertContains('.Lmir4_entry:', T);
  { the exit block comes next: no jump to it; the constant is an operand }
  AssertContains('.Lmir4_exit:', T);
  AssertFalse('a jump to the next block', Pos('jmp .Lmir4_exit', T) >= 0);
  { the second operand is taken where it lives, the constant as it is }
  AssertContains('addq -8(%rbp), %rax', T);
  AssertContains('addq $3, %rax', T);
  L.Free();
  F.Free();
end;

procedure TMirLowerTests.TestThreadVariableIsReachedThroughTheThreadBlock;
var
  F: TMirFunction;
  B: TMirBuilder;
  L: TStringList;
  P: Int;
begin
  F := TMirFunction.Create('Depth', mtI64);
  B := TMirBuilder.Create(F);
  B.StartBlock('entry');
  P := B.TlsAddr('GDepth');
  B.Ret(mtI64, B.R(B.Load(mtI64, B.R(P, mtPtr)), mtI64));
  B.Free();
  L := TStringList.Create();
  EmitX86_64(F, 4, L);
  AssertContains('movq %fs:0, %rax', L.Text);
  AssertContains('leaq GDepth@tpoff(%rax), %rax', L.Text);
  L.Free();
  F.Free();
end;

procedure TMirLowerTests.TestFloatsTravelInTheFloatRegisters;
var
  A: TAnalysed;
  F: TMirFunction;
  L: TStringList;
  T: string;
begin
  A := TAnalysed.Create('''
    program P;
    function Scale(N: Int64; A: Float64; K: Float64): Float64;
    begin
      Result := A * K + N;
    end;
    function Twice(V: Float64): Float64;
    begin
      Result := Scale(3, V, 2.0);
    end;
    begin
    end.
    ''');
  F := LowerRoutine(A.Routine('Scale'));
  T := MirFunctionText(F);
  AssertContains('func @Scale(%0: i64, %1: f64, %2: f64): f64', T);
  AssertContains('fmul f64 %1, %2', T);
  AssertContains('sitofp i64 %0 to f64', T);
  L := TStringList.Create();
  EmitX86_64(F, 4, L);
  T := L.Text;
  { each kind counts its own registers: the integer is the first of its
    kind, the floats the first and second of theirs }
  AssertContains('%xmm0, ', T);
  AssertContains('%xmm1, ', T);
  AssertContains('mulsd %xmm0, %xmm1', T);
  AssertContains('cvtsi2sdq %rax, %xmm0', T);
  { the result goes back in the float register }
  AssertContains('movq %rax, %xmm0', T);
  L.Free();
  F.Free();
  F := LowerRoutine(A.Routine('Twice'));
  T := MirFunctionText(F);
  AssertContains('fconst f64 2.0', T);
  AssertContains('call f64 @Scale(i64 3, f64 %0, f64 ', T);
  L := TStringList.Create();
  EmitX86_64(F, 5, L);
  T := L.Text;
  AssertContains('.double 2.0', T);
  AssertContains('movq $3, %rdi', T);
  AssertContains('callq Scale', T);
  AssertContains('movq %xmm0, %rax', T);
  L.Free();
  F.Free();
end;

procedure TMirLowerTests.TestFloatComparisonIsFalseForANaN;
var
  A: TAnalysed;
  F: TMirFunction;
  L: TStringList;
  T: string;
begin
  A := TAnalysed.Create('''
    program P;
    function Same(A, B: Float64): Boolean;
    begin
      Result := A = B;
    end;
    function Below(A, B: Float64): Boolean;
    begin
      Result := A < B;
    end;
    begin
    end.
    ''');
  F := LowerRoutine(A.Routine('Same'));
  AssertContains('fcmp eq f64 %0, %1', MirFunctionText(F));
  L := TStringList.Create();
  EmitX86_64(F, 4, L);
  T := L.Text;
  { equal and ordered: an unordered comparison sets the parity flag }
  AssertContains('ucomisd %xmm0, %xmm1', T);
  AssertContains('sete %al', T);
  AssertContains('setnp %cl', T);
  L.Free();
  F.Free();
  F := LowerRoutine(A.Routine('Below'));
  L := TStringList.Create();
  EmitX86_64(F, 5, L);
  T := L.Text;
  { asked as B above A, so that the unordered case reads false }
  AssertContains('ucomisd %xmm1, %xmm0', T);
  AssertContains('seta %al', T);
  L.Free();
  F.Free();
end;

procedure TMirLowerTests.TestReleaseOfNilMakesNoCall;
var
  F: TMirFunction;
  B: TMirBuilder;
  L: TStringList;
  T: string;
  P: Int;
begin
  F := TMirFunction.Create('Drop', mtVoid);
  B := TMirBuilder.Create(F);
  P := B.AddParam(mtPtr);
  B.StartBlock('entry');
  B.Release(akString, B.R(P, mtPtr));
  B.RetVoid();
  B.Free();
  L := TStringList.Create();
  EmitX86_64(F, 4, L);
  T := L.Text;
  { the runtime returns at once for nil: the test is made here and the
    call skipped }
  AssertContains('testq %rdi, %rdi', T);
  AssertContains('je .Lmirz4_1', T);
  AssertTrue('the call comes after the test: ' + T,
    Pos('je .Lmirz4_1', T) < Pos('callq _StringRelease', T));
  AssertTrue('the label comes after the call: ' + T,
    Pos('callq _StringRelease', T) < Pos('.Lmirz4_1:', T));
  L.Free();
  F.Free();
end;

procedure TMirLowerTests.TestInterfaceCallGoesThroughItsTable;
var
  A: TAnalysed;
  F: TMirFunction;
  T: string;
begin
  A := TAnalysed.Create('''
    program P;
    type
      IShape = interface
        function Area(): Int64;
        procedure Grow(N: Int64);
      end;
    procedure GrowBy(S: IShape; N: Int64);
    begin
      S.Grow(N);
    end;
    function None(): IShape;
    begin
      Result := nil;
    end;
    begin
    end.
    ''');
  F := LowerRoutine(A.Routine('GrowBy'));
  T := MirFunctionText(F);
  { the two words arrive in two registers and are kept in the frame, with a
    reference to the object until the routine leaves }
  AssertContains('func @GrowBy(%0: ptr, %1: ptr, %2: i64): void', T);
  AssertContains('slot $i.s 16 8 fields class 0', T);
  AssertContains('retain class %0', T);
  { Grow is the interface's second method: the second entry of the table }
  AssertContains('add ptr %7, 8', T);
  AssertContains('calli void %9(ptr %6, i64 %2)', T);
  F.Free();
  F := LowerRoutine(A.Routine('None'));
  T := MirFunctionText(F);
  { the result is two words of the caller's, reached through a pointer
    that comes first; nil gives up the object they held }
  AssertContains('func @None(%0: ptr): void', T);
  AssertContains('release class', T);
  AssertContains('store ptr 0, %0', T);
  F.Free();
end;

procedure TMirLowerTests.TestEmitterReturnsEarlyWithoutAFrame;
var
  A: TAnalysed;
  F: TMirFunction;
  L: TStringList;
  T: string;
begin
  A := TAnalysed.Create('''
    program P;
    function Down(N: Int): Int;
    begin
      if N < 2 then
        Result := N
      else
        Result := Down(N - 1) + N;
    end;
    begin
    end.
    ''');
  F := LowerRoutine(A.Routine('Down'));
  L := TStringList.Create();
  EmitX86_64(F, 4, L);
  T := L.Text;
  { the way that returns the argument comes first, before any frame: the
    test on the argument's register, the value, the return }
  AssertTrue('the test comes before the frame',
    (Pos('cmpq $2, %rdi', T) >= 0) and (Pos('cmpq $2, %rdi', T) < Pos('pushq %rbp', T)));
  AssertContains('jge .Lmir4.whole', T);
  AssertContains('movq %rdi, %rax', T);
  AssertContains('.Lmir4.whole:', T);
  { N lives across the call, in a register a call preserves; N - 1 is
    computed straight into the register the argument goes in }
  AssertContains('movq %rdi, %rbx', T);
  AssertContains('leaq -1(%rbx), %rdi', T);
  L.Free();
  F.Free();
end;

initialization
  RegisterTest(TMirLowerTests);

end.
