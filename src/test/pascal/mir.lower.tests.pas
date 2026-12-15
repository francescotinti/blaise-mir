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
    procedure TestStringParameterIsRefused;
    procedure TestConstParameterIsRefused;
    procedure TestDivisionIsRefused;
    procedure TestGlobalAssignmentIsRefused;
    procedure TestBooleanOperatorWithCallOnTheRightIsRefused;
    procedure TestEmitterFramesEveryRegister;
  end;

implementation

uses
  SysUtils, Classes, uLexer, uParser, uAST, uSemantic,
  mir.instr, mir.print, mir.verify, mir.lower, mir.emit.x86_64;

type
  { Keeps the analysed program alive while a test looks at it. }
  TAnalysed = class
  public
    Lexer: TLexer;
    Parser: TParser;
    Prog: TProgram;
    Semantic: TSemanticAnalyser;
    constructor Create(const ASource: string);
    function Routine(const AName: string): TMethodDecl;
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
  I: Int;
begin
  for I := 0 to Prog.Block.ProcDecls.Count - 1 do
    if SameText(TMethodDecl(Prog.Block.ProcDecls.Items[I]).Name, AName) then
      Exit(TMethodDecl(Prog.Block.ProcDecls.Items[I]));
  raise Exception.Create('no routine ' + AName + ' in the test source');
end;

function TMirLowerTests.Lower(const ASource, ARoutine: string): string;
var
  A: TAnalysed;
  F: TMirFunction;
  E: TStringList;
begin
  A := TAnalysed.Create(ASource);
  F := LowerRoutine(A.Routine(ARoutine));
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
begin
  Result := '';
  A := TAnalysed.Create(ASource);
  try
    LowerRoutine(A.Routine(ARoutine)).Free();
  except
    on E: EMirUnsupported do
      Result := E.Message;
  end;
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
      br for1
    for1:
      %4 = icmp sle i64 %2, %3
      condbr %4, body2, done5
    body2:
      %5 = add i64 %1, %2
      %1 = copy i64 %5
      br step3
    step3:
      %6 = icmp eq i64 %2, %3
      condbr %6, done5, next4
    next4:
      %7 = add i64 %2, 1
      %2 = copy i64 %7
      br body2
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

procedure TMirLowerTests.TestStringParameterIsRefused;
begin
  AssertEquals('parameter S of type string', Refusal('''
    program P;
    function Len(S: string): Int;
    begin
      Result := 0;
    end;
    begin
    end.
    ''', 'Len'));
end;

procedure TMirLowerTests.TestConstParameterIsRefused;
begin
  AssertEquals('var, out, const or open-array parameter N', Refusal('''
    program P;
    function Same(const N: Int): Int;
    begin
      Result := N;
    end;
    begin
    end.
    ''', 'Same'));
end;

procedure TMirLowerTests.TestDivisionIsRefused;
begin
  AssertEquals('binary operator 4', Refusal('''
    program P;
    function Half(N: Int): Int;
    begin
      Result := N div 2;
    end;
    begin
    end.
    ''', 'Half'));
end;

procedure TMirLowerTests.TestGlobalAssignmentIsRefused;
begin
  AssertEquals('assignment to G, which is not a local', Refusal('''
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

procedure TMirLowerTests.TestBooleanOperatorWithCallOnTheRightIsRefused;
begin
  AssertEquals('Boolean operator whose right operand makes a call', Refusal('''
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
  { five registers: two parameters, Result, two temporaries -> 40 bytes,
    rounded up to keep the stack 16-byte aligned }
  AssertContains('subq $48, %rsp', T);
  AssertContains('movq %rdi, -8(%rbp)', T);
  AssertContains('movq %rsi, -16(%rbp)', T);
  AssertContains('.Lmir4_entry:', T);
  AssertContains('jmp .Lmir4_exit', T);
  AssertContains('addq %rcx, %rax', T);
  L.Free();
  F.Free();
end;

initialization
  RegisterTest(TMirLowerTests);

end.
