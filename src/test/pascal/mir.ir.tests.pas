{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit Mir.Ir.Tests;

{ The IR on its own: building, printing, reading back, verifying. }

interface

uses
  blaise.testing;

type
  TMirIrTests = class(TTestCase)
  private
    function Errors(const ASource: string): string;
    procedure AssertRejects(const AExpected, ASource: string);
    function Cells(const ASource: string): string;
    function Machines(const ASource: string): string;
    function Scanned(const ASource: string): string;
  published
    procedure TestCellsOfALoopLiveInMachineRegisters;
    procedure TestCellsLiveAcrossACallTakeRegistersACallPreserves;
    procedure TestCopyNothingReadsIsDropped;
    procedure TestVariablesOfARoutineWithATryStayInTheFrame;
    procedure TestRetainAndReleaseOfALiteralAreDropped;
    procedure TestRegistersDeadInTheirBlockShareCells;
    procedure TestRegisterReadInAnotherBlockKeepsItsCell;
    procedure TestRegisterAssignedTwiceKeepsItsCell;
    procedure TestResultNeverSharesACellWithItsOperands;
    procedure TestBuilderPrintsFib;
    procedure TestEveryInstructionRoundTrips;
    procedure TestCommentsAndBlankLinesAreSkipped;
    procedure TestParseErrorNamesTheLine;
    procedure TestUnknownInstructionIsAParseError;
    procedure TestWellFormedFunctionVerifies;
    procedure TestRegisterMayBeReassigned;
    procedure TestBlockWithoutTerminator;
    procedure TestTerminatorInTheMiddle;
    procedure TestEmptyBlock;
    procedure TestDuplicateBlock;
    procedure TestUnknownBranchTarget;
    procedure TestUnknownSlot;
    procedure TestRegisterNeverAssigned;
    procedure TestRegisterUsedAtAnotherType;
    procedure TestRegisterAssignedTwoTypes;
    procedure TestRetTypeMismatch;
    procedure TestIntegerOpOnFloat;
    procedure TestBadConversion;
    procedure TestVoidCallWithResult;
    procedure TestUseBeforeAssignmentOnOnePath;
    procedure TestAssignedOnBothPaths;
    procedure TestLoopCarriedRegister;
    procedure TestManagedSlotRoundTrips;
    procedure TestManagedSlotMustHoldOneReference;
    procedure TestRecordSlotRoundTrips;
    procedure TestRecordSlotListsReferencesItCanHold;
    procedure TestFunctionWithManagedSlotsReturnsFromItsLastBlock;
    procedure TestTryRoundTrips;
    procedure TestLineMarkerRoundTrips;
    procedure TestThreadAddressRoundTrips;
    procedure TestFoldedAddressesRoundTrip;
    procedure TestAddressesFoldIntoLoadsAndStores;
    procedure TestSumIsNotFoldedOnceItsRegisterIsAssignedAgain;
    procedure TestScanSharesPlacesBetweenRegistersThatDoNotMeet;
    procedure TestScanKeepsInTheFrameWhatAHandlerReads;
    procedure TestScanFollowsMoreThanSixtyFourRegisters;
    procedure TestConditionWithAndBranchesOnEachPart;
    procedure TestBranchOnANegation;
    procedure TestConstantsAndCopiesAreReadThrough;
    procedure TestLoadIsNotRepeatedUntilSomethingMayChangeIt;
    procedure TestSlotWhoseAddressIsTakenIsForgottenAtACall;
    procedure TestFloatInstructionsRoundTrip;
    procedure TestTwoWordResultsOfEitherClassRoundTrip;
    procedure TestSecondWordMustFollowACall;
    procedure TestWeakSlotRoundTrips;
    procedure TestTryNeedsAnExceptionFrameSlot;
    procedure TestRegisterAssignedInATryBodyIsNotAssignedInItsHandler;
  end;

implementation

uses
  SysUtils, Classes, mir.types, mir.instr, mir.build, mir.print, mir.parse,
  mir.verify, mir.homes, mir.arc, mir.live, mir.opt;

const
  FIB = '''
    func @Fib(%0: i64): i64 {
    entry:
      %1 = icmp slt i64 %0, 2
      condbr %1, base, rec
    base:
      ret i64 %0
    rec:
      %2 = sub i64 %0, 1
      %3 = call i64 @Fib(i64 %2)
      %4 = sub i64 %0, 2
      %5 = call i64 @Fib(i64 %4)
      %6 = add i64 %3, %5
      ret i64 %6
    }
    ''';

function Norm(const S: string): string;
begin
  Result := Trim(S);
end;

function TMirIrTests.Errors(const ASource: string): string;
var
  M: TMirModule;
  E: TStringList;
begin
  M := ParseMirModule(ASource);
  E := MirVerifyModule(M);
  Result := Norm(E.Text);
  E.Free();
  M.Free();
end;

procedure TMirIrTests.AssertRejects(const AExpected, ASource: string);
begin
  AssertEquals(AExpected, Errors(ASource));
end;

procedure TMirIrTests.TestBuilderPrintsFib;
var
  F: TMirFunction;
  B: TMirBuilder;
  N, C, A, X, Y, S: Int;
begin
  F := TMirFunction.Create('Fib', mtI64);
  B := TMirBuilder.Create(F);
  N := B.AddParam(mtI64);
  B.StartBlock('entry');
  C := B.Compare(moICmp, mcSLt, B.R(N, mtI64), B.Imm(2, mtI64));
  B.CondBr(B.R(C, mtI8), 'base', 'rec');
  B.StartBlock('base');
  B.Ret(mtI64, B.R(N, mtI64));
  B.StartBlock('rec');
  A := B.Binary(moSub, mtI64, B.R(N, mtI64), B.Imm(1, mtI64));
  X := B.Call('Fib', mtI64, [B.R(A, mtI64)]);
  A := B.Binary(moSub, mtI64, B.R(N, mtI64), B.Imm(2, mtI64));
  Y := B.Call('Fib', mtI64, [B.R(A, mtI64)]);
  S := B.Binary(moAdd, mtI64, B.R(X, mtI64), B.R(Y, mtI64));
  B.Ret(mtI64, B.R(S, mtI64));
  AssertEquals(Norm(FIB), Norm(MirFunctionText(F)));
  B.Free();
  F.Free();
end;

procedure TMirIrTests.TestEveryInstructionRoundTrips;
const
  SRC = '''
    func @All(%0: i64, %1: ptr, %2: f64): void {
      slot $tmp 16 8
    entry:
      %3 = copy i64 %0
      %4 = add i64 %3, -1
      %5 = sdiv i64 %4, 3
      %6 = udiv i64 %5, 3
      %7 = srem i64 %6, 3
      %8 = urem i64 %7, 3
      %9 = and i64 %8, 255
      %10 = or i64 %9, 1
      %11 = xor i64 %10, 1
      %12 = shl i64 %11, 2
      %13 = lshr i64 %12, 1
      %14 = ashr i64 %13, 1
      %15 = mul i64 %14, %0
      %16 = fadd f64 %2, %2
      %17 = fsub f64 %16, %2
      %18 = fmul f64 %17, %2
      %19 = fdiv f64 %18, 4607182418800017408
      %20 = icmp ule i64 %15, 9
      %21 = fcmp sge f64 %19, %2
      %22 = trunc i64 %15 to i32
      %23 = sext i32 %22 to i64
      %24 = zext i8 %20 to i64
      %25 = sitofp i64 %24 to f64
      %26 = fptosi f64 %25 to i32
      %27 = fptrunc f64 %25 to f32
      %28 = fpext f32 %27 to f64
      %29 = bitcast f64 %28 to i64
      %30 = slotaddr $tmp
      store i64 %29, %30
      %31 = load i64, %30
      %32 = symaddr @__s0
      %33 = call ptr @_StringConcat(ptr %32, ptr %1)
      call void @_SysWriteNewline(i32 1)
      %34 = calli i64 %1(i64 %31, ptr %33)
      calli void %1()
      retain string %33
      release class %1
      boundscheck i64 %34, %0
      condbr %21, done, dead
    done:
      br out
    out:
      ret void
    dead:
      unreachable
    }

    func @Second(): i32 {
    entry:
      ret i32 0
    }
    ''';
var
  M: TMirModule;
  E: TStringList;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  E := MirVerifyModule(M);
  AssertEquals('', Norm(E.Text));
  E.Free();
  M.Free();
end;

procedure TMirIrTests.TestCommentsAndBlankLinesAreSkipped;
var
  M: TMirModule;
begin
  M := ParseMirModule('''
    ; a module

    func @F(): void {   ; header
    entry:              ; the only block
      ret void          ; done
    }
    ''');
  AssertEquals(1, M.Functions.Count);
  AssertEquals('ret void', MirInstrText(M.Func(0).Block(0).Instr(0)));
  M.Free();
end;

procedure TMirIrTests.TestParseErrorNamesTheLine;
var
  Msg: string;
begin
  Msg := '';
  try
    ParseMirModule('''
      func @F(): void {
      entry:
        %0 = add i64 1
        ret void
      }
      ''');
  except
    on E: EMirParseError do
      Msg := E.Message;
  end;
  AssertEquals('line 3: expected '','' but the line ends', Msg);
end;

procedure TMirIrTests.TestUnknownInstructionIsAParseError;
var
  Msg: string;
begin
  Msg := '';
  try
    ParseMirModule('''
      func @F(): void {
      entry:
        frobnicate i64 1
      }
      ''');
  except
    on E: EMirParseError do
      Msg := E.Message;
  end;
  AssertEquals('line 3: unknown instruction ''frobnicate''', Msg);
end;

procedure TMirIrTests.TestWellFormedFunctionVerifies;
begin
  AssertEquals('', Errors(FIB));
end;

procedure TMirIrTests.TestRegisterMayBeReassigned;
begin
  AssertEquals('', Errors('''
    func @F(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %1 = add i64 %1, %0
      ret i64 %1
    }
    '''));
end;

procedure TMirIrTests.TestBlockWithoutTerminator;
begin
  AssertRejects('func @F, block entry: the block does not end in a terminator', '''
    func @F(): void {
    entry:
      %0 = copy i64 1
    }
    ''');
end;

procedure TMirIrTests.TestTerminatorInTheMiddle;
begin
  AssertRejects('func @F, block entry: ret is not the last instruction', '''
    func @F(): void {
    entry:
      ret void
      ret void
    }
    ''');
end;

procedure TMirIrTests.TestEmptyBlock;
begin
  AssertRejects('func @F, block gap: the block is empty', '''
    func @F(): void {
    entry:
      br gap
    gap:
    }
    ''');
end;

procedure TMirIrTests.TestDuplicateBlock;
begin
  AssertRejects('func @F, block entry: duplicate block name', '''
    func @F(): void {
    entry:
      ret void
    entry:
      ret void
    }
    ''');
end;

procedure TMirIrTests.TestUnknownBranchTarget;
begin
  AssertRejects('func @F, block entry: br to unknown block nowhere', '''
    func @F(): void {
    entry:
      br nowhere
    }
    ''');
end;

procedure TMirIrTests.TestUnknownSlot;
begin
  AssertRejects('func @F, block entry: no slot named $missing', '''
    func @F(): void {
      slot $tmp 8 8
    entry:
      %0 = slotaddr $missing
      ret void
    }
    ''');
end;

procedure TMirIrTests.TestRegisterNeverAssigned;
begin
  AssertRejects('func @F, block entry: register %7 is used but never assigned', '''
    func @F(): i64 {
    entry:
      ret i64 %7
    }
    ''');
end;

procedure TMirIrTests.TestRegisterUsedAtAnotherType;
begin
  AssertRejects('func @F, block entry: register %0 is i32 but is used as i64', '''
    func @F(%0: i32): i64 {
    entry:
      ret i64 %0
    }
    ''');
end;

procedure TMirIrTests.TestRegisterAssignedTwoTypes;
begin
  AssertRejects('func @F, block entry: register %0 is assigned both i64 and i32', '''
    func @F(): void {
    entry:
      %0 = copy i64 1
      %0 = copy i32 1
      ret void
    }
    ''');
end;

procedure TMirIrTests.TestRetTypeMismatch;
begin
  AssertRejects('func @F, block entry: ret i32 in a function returning i64', '''
    func @F(): i64 {
    entry:
      ret i32 0
    }
    ''');
end;

procedure TMirIrTests.TestIntegerOpOnFloat;
begin
  AssertRejects('func @F, block entry: add works on integers, not f64', '''
    func @F(%0: f64): f64 {
    entry:
      %1 = add f64 %0, %0
      ret f64 %1
    }
    ''');
end;

procedure TMirIrTests.TestBadConversion;
begin
  AssertRejects('func @F, block entry: sext cannot convert i64 to i32', '''
    func @F(%0: i64): i32 {
    entry:
      %1 = sext i64 %0 to i32
      ret i32 %1
    }
    ''');
end;

procedure TMirIrTests.TestVoidCallWithResult;
begin
  AssertRejects(
    'func @F, block entry: register %0 is assigned a void value' + #10 +
    'func @F, block entry: call assigns no register', '''
    func @F(): void {
    entry:
      %0 = call void @G()
      ret void
    }
    ''');
end;

procedure TMirIrTests.TestUseBeforeAssignmentOnOnePath;
begin
  AssertRejects('func @F, block join: register %2 may be used before it is assigned', '''
    func @F(%0: i8): i64 {
    entry:
      condbr %0, yes, no
    yes:
      %2 = copy i64 1
      br join
    no:
      br join
    join:
      ret i64 %2
    }
    ''');
end;

procedure TMirIrTests.TestAssignedOnBothPaths;
begin
  AssertEquals('', Errors('''
    func @F(%0: i8): i64 {
    entry:
      condbr %0, yes, no
    yes:
      %2 = copy i64 1
      br join
    no:
      %2 = copy i64 2
      br join
    join:
      ret i64 %2
    }
    '''));
end;

procedure TMirIrTests.TestLoopCarriedRegister;
begin
  AssertEquals('', Errors('''
    func @Sum(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = copy i64 0
      br head
    head:
      %3 = icmp slt i64 %2, %0
      condbr %3, body, done
    body:
      %1 = add i64 %1, %2
      %2 = add i64 %2, 1
      br head
    done:
      ret i64 %1
    }
    '''));
end;

procedure TMirIrTests.TestManagedSlotRoundTrips;
const
  SRC = '''
    func @Keep(%0: ptr): void {
      slot $buf 16 8
      slot $s 8 8 managed string
      slot $o 8 8 managed class
    entry:
      retain string %0
      %1 = slotaddr $s
      store ptr %0, %1
      br exit
    exit:
      %2 = slotaddr $s
      %3 = load ptr, %2
      release string %3
      ret void
    }
    ''';
var
  M: TMirModule;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  AssertTrue('the slot is managed', M.Func(0).FindSlot('o').Managed);
  AssertFalse('a plain slot is not', M.Func(0).FindSlot('buf').Managed);
  AssertEquals('', Errors(SRC));
  M.Free();
end;

procedure TMirIrTests.TestTryRoundTrips;
const
  SRC = '''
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
    ''';
var
  M: TMirModule;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  AssertEquals('', Errors(SRC));
  M.Free();
end;

{ The cell of each register of the first function, then the count: '0 1 1 / 2'. }
function TMirIrTests.Cells(const ASource: string): string;
var
  M: TMirModule;
  H: TMirHomes;
  I: Int;
begin
  M := ParseMirModule(ASource);
  { the sharing of cells is what these tests are about: without the machine
    registers no register is transient, and each has a cell }
  MirHomesPromote := False;
  try
    H := TMirHomes.Create(M.Func(0));
  finally
    MirHomesPromote := True;
  end;
  Result := '';
  for I := 0 to M.Func(0).RegCount - 1 do
    Result := Result + IntToStr(H.Cell[I]) + ' ';
  Result := Result + '/ ' + IntToStr(H.Count);
  H.Free();
  M.Free();
end;

{ Where each register of the first function lives: the number of its
  machine register, or 'f' for the frame. }
function TMirIrTests.Machines(const ASource: string): string;
var
  M: TMirModule;
  H: TMirHomes;
  I: Int;
begin
  M := ParseMirModule(ASource);
  H := TMirHomes.Create(M.Func(0));
  Result := '';
  for I := 0 to M.Func(0).RegCount - 1 do
  begin
    if H.Transient[I] then
      Result := Result + 't'
    else if H.Machine[H.Cell[I]] >= 0 then
      Result := Result + IntToStr(H.Machine[H.Cell[I]])
    else
      Result := Result + 'f';
    if I < M.Func(0).RegCount - 1 then
      Result := Result + ' ';
  end;
  H.Free();
  M.Free();
end;

{ Where the linear scan of the optimiser puts each register: t for a
  transient one, the machine register's number, or f and the frame's cell. }
function TMirIrTests.Scanned(const ASource: string): string;
var
  M: TMirModule;
  H: TMirHomes;
  I: Int;
begin
  M := ParseMirModule(ASource);
  MirOpt := True;
  try
    H := TMirHomes.Create(M.Func(0));
  finally
    MirOpt := False;
  end;
  Result := '';
  for I := 0 to M.Func(0).RegCount - 1 do
  begin
    if H.Transient[I] then
      Result := Result + 't'
    else if H.Cell[I] < 0 then
      Result := Result + '-'
    else if H.Machine[H.Cell[I]] >= 0 then
      Result := Result + IntToStr(H.Machine[H.Cell[I]])
    else
      Result := Result + 'f' + IntToStr(H.Frame[H.Cell[I]]);
    if I < M.Func(0).RegCount - 1 then
      Result := Result + ' ';
  end;
  Result := Result + ' / ' + IntToStr(H.MachineUsed) + ' ' + IntToStr(H.FrameCount);
  H.Free();
  M.Free();
end;

procedure TMirIrTests.TestScanSharesPlacesBetweenRegistersThatDoNotMeet;
begin
  { %1 and %6 hold a value across a call and take, one after the other, the
    one register a call preserves that the routine saves; %0, %3 and %5
    follow each other in one that it does not preserve, %7 has the other }
  AssertEquals('5 0 t 5 t 5 0 6 t t / 1 0', Scanned('''
    func @F(%0: i64): i64 {
    entry:
      %1 = call i64 @G(i64 %0)
      %2 = add i64 %1, %1
      %3 = call i64 @G(i64 %2)
      %7 = add i64 %3, %1
      br next
    next:
      %4 = add i64 %3, %7
      %5 = call i64 @G(i64 %4)
      %6 = add i64 %5, %5
      %8 = call i64 @G(i64 %6)
      %9 = add i64 %8, %6
      ret i64 %9
    }
    '''));
end;

procedure TMirIrTests.TestScanKeepsInTheFrameWhatAHandlerReads;
begin
  { %1 is written in the body and read after the handler: the frame.  %0
    and %5 are not read once an exception has come back, and take machine
    registers though the routine has a try }
  AssertEquals('0 f0 t t t 1 / 2 1', Scanned('''
    func @Guarded(%0: i64): i64 {
      slot $exc 512 16
    entry:
      %1 = copy i64 0
      %5 = add i64 %0, %0
      try $exc, body, caught
    body:
      %2 = call i64 @G(i64 %0)
      %3 = add i64 %2, %5
      %4 = add i64 %3, %5
      %1 = add i64 %4, %0
      br done
    caught:
      br done
    done:
      ret i64 %1
    }
    '''));
end;

procedure TMirIrTests.TestScanFollowsMoreThanSixtyFourRegisters;
var
  S, Sum: string;
  I: Int;
begin
  S := 'func @F(%0: i64): i64 {' + #10 + 'entry:' + #10;
  Sum := '';
  for I := 1 to 70 do
    S := S + '  %' + IntToStr(I) + ' = add i64 %0, ' + IntToStr(I) + #10;
  S := S + '  br next' + #10 + 'next:' + #10;
  S := S + '  %71 = add i64 %1, %2' + #10;
  for I := 3 to 70 do
    S := S + '  %' + IntToStr(69 + I) + ' = add i64 %' + IntToStr(68 + I) + ', %' + IntToStr(I) + #10;
  S := S + '  ret i64 %139' + #10 + '}' + #10;
  { seventy values live from one block into the next: none is given up on.
    Two fit the registers a call does not preserve; one use each does not
    pay for saving another, so the rest share nothing and are in the frame }
  Sum := Scanned(S);
  AssertEquals('5 6 f0 f1 ', Copy(Sum, 0, 10));
  AssertEquals(' / 0 69', Copy(Sum, Length(Sum) - 7, 7));
end;

procedure TMirIrTests.TestCellsOfALoopLiveInMachineRegisters;
begin
  { the counter and the total are used in the loop, eight times as heavy:
    they take the first registers, and with no call in the routine those
    are the two a call does not preserve, which cost nothing to use; the
    parameter, read once, the frame.  The comparison is read by the branch
    after it and the sum by the return: transient, they need no place at
    all }
  AssertEquals('f 5 6 t t', Machines('''
    func @Sum(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = copy i64 0
      br loop
    loop:
      %2 = add i64 %2, %1
      %1 = add i64 %1, 1
      %3 = icmp slt i64 %1, 10
      condbr %3, loop, done
    done:
      %4 = add i64 %2, %0
      ret i64 %4
    }
    '''));
end;

procedure TMirIrTests.TestCellsLiveAcrossACallTakeRegistersACallPreserves;
begin
  { the same loop with a call in it: the counter and the total have to
    come through the call }
  AssertEquals('f 0 1 t t', Machines('''
    func @Sum(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = copy i64 0
      br loop
    loop:
      call void @Tick()
      %2 = add i64 %2, %1
      %1 = add i64 %1, 1
      %3 = icmp slt i64 %1, 10
      condbr %3, loop, done
    done:
      %4 = add i64 %2, %0
      ret i64 %4
    }
    '''));
end;

procedure TMirIrTests.TestCopyNothingReadsIsDropped;
var
  M: TMirModule;
  T: string;
begin
  { the zero %1 starts with is written over on both ways to the return;
    in @Kept one way reads it }
  M := ParseMirModule('''
    func @Pick(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = icmp slt i64 %0, 2
      condbr %2, small, big
    small:
      %1 = copy i64 %0
      br done
    big:
      %1 = copy i64 7
      br done
    done:
      ret i64 %1
    }

    func @Kept(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = icmp slt i64 %0, 2
      condbr %2, small, done
    small:
      %1 = copy i64 %0
      br done
    done:
      ret i64 %1
    }
    ''');
  AssertEquals(1, MirDropDeadCopies(M.Func(0)));
  T := MirFunctionText(M.Func(0));
  AssertFalse('the zero is still there', Pos('copy i64 0', T) >= 0);
  AssertEquals(0, MirDropDeadCopies(M.Func(1)));
  M.Free();
end;

procedure TMirIrTests.TestRetainAndReleaseOfALiteralAreDropped;
var
  M: TMirModule;
  T: string;
begin
  { %2 is a literal's characters: immortal.  %3 is loaded, and %5 is a
    literal only in another block: both keep their instruction. }
  M := ParseMirModule('''
    func @Name(%0: ptr): void {
    entry:
      %1 = symaddr @__s7
      %2 = add ptr %1, 24
      retain string %2
      %3 = load ptr, %0
      release string %3
      store ptr %2, %0
      %4 = symaddr @__s8
      %5 = add ptr %4, 24
      br next
    next:
      retain string %5
      ret void
    }
    ''');
  AssertEquals(1, MirDropDeadArc(M.Func(0)));
  T := MirFunctionText(M.Func(0));
  AssertFalse('the retain of the literal', Pos('retain string %2', T) >= 0);
  AssertTrue('the release of what was loaded', Pos('release string %3', T) >= 0);
  AssertTrue('the retain in the other block', Pos('retain string %5', T) >= 0);
  M.Free();
end;

procedure TMirIrTests.TestVariablesOfARoutineWithATryStayInTheFrame;
begin
  { %1 is written inside the try and read after it: in a machine register
    it would be stale once an exception came back.  The values of one
    block are safe there, and the one used often enough takes a register. }
  AssertEquals('f f 0 1 t', Machines('''
    func @Guarded(%0: i64): i64 {
      slot $exc 512 16
    entry:
      %1 = copy i64 0
      try $exc, body, caught
    body:
      %2 = add i64 %0, 1
      %3 = add i64 %2, %2
      %4 = add i64 %3, %2
      %1 = add i64 %4, %3
      br done
    caught:
      br done
    done:
      ret i64 %1
    }
    '''));
end;

procedure TMirIrTests.TestRegistersDeadInTheirBlockShareCells;
begin
  { the parameter has its own cell; each step's value dies at the next }
  AssertEquals('0 1 2 1 2 / 3', Cells('''
    func @F(%0: i64): i64 {
    entry:
      %1 = add i64 %0, 1
      %2 = add i64 %1, 1
      %3 = add i64 %2, 1
      %4 = add i64 %3, 1
      ret i64 %4
    }
    '''));
end;

procedure TMirIrTests.TestRegisterReadInAnotherBlockKeepsItsCell;
begin
  { %1 is read in 'next': it cannot share.  %2 and %3 are local to their
    blocks and take the same pool cell. }
  AssertEquals('0 1 2 2 / 3', Cells('''
    func @F(%0: i64): i64 {
    entry:
      %1 = add i64 %0, 1
      %2 = add i64 %0, 2
      call void @Use(i64 %2)
      br next
    next:
      %3 = add i64 %1, 3
      ret i64 %3
    }
    '''));
end;

procedure TMirIrTests.TestRegisterAssignedTwiceKeepsItsCell;
begin
  AssertEquals('0 1 2 / 3', Cells('''
    func @F(%0: i64): i64 {
    entry:
      %1 = copy i64 0
      %2 = add i64 %1, %0
      %1 = add i64 %2, 1
      ret i64 %1
    }
    '''));
end;

procedure TMirIrTests.TestResultNeverSharesACellWithItsOperands;
begin
  { %1 and %2 are both read for the last time by the instruction that
    defines %3: %3 takes a third cell, and only then are theirs free }
  AssertEquals('0 1 2 3 2 / 4', Cells('''
    func @F(%0: i64): i64 {
    entry:
      %1 = add i64 %0, 1
      %2 = add i64 %0, 2
      %3 = add i64 %1, %2
      %4 = add i64 %3, %3
      ret i64 %4
    }
    '''));
end;

procedure TMirIrTests.TestThreadAddressRoundTrips;
const
  SRC = '''
    func @F(%0: i64): i64 {
    entry:
      %1 = tlsaddr @GDepth
      %2 = load i64, %1
      %3 = add i64 %2, %0
      store i64 %3, %1
      ret i64 %3
    }
    ''';
var
  M: TMirModule;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  AssertEquals('', Errors(SRC));
  M.Free();
end;

procedure TMirIrTests.TestFoldedAddressesRoundTrip;
const
  SRC = '''
    func @F(%0: ptr): i64 {
      slot $tmp 16 8
    entry:
      %1 = load i64, %0, 8
      store i64 %1, $tmp, 8
      store i64 5, $tmp
      %2 = load i64, @Count, -8
      store i64 %2, @Count
      store i64 %2, %0, 24
      ret i64 %2
    }
    ''';
var
  M: TMirModule;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  AssertEquals('', Errors(SRC));
  M.Free();
  AssertRejects('func @F, block entry: no slot named $gone', '''
    func @F(): i64 {
    entry:
      %1 = load i64, $gone, 8
      ret i64 %1
    }
    ''');
end;

procedure TMirIrTests.TestAddressesFoldIntoLoadsAndStores;
var
  M: TMirModule;
begin
  { a slot's address is the same in every block; a field's is its object
    and a constant }
  M := ParseMirModule('''
    func @F(%0: ptr): i64 {
      slot $tmp 16 8
    entry:
      %1 = slotaddr $tmp
      %2 = add ptr %1, 8
      %3 = add ptr %0, 16
      %4 = load i64, %3
      store i64 %4, %2
      %5 = symaddr @Count
      br next
    next:
      %6 = load i64, %2
      store i64 %6, %5
      store i64 0, %1
      ret i64 %6
    }
    ''');
  AssertEquals(6, MirFoldAddresses(M.Func(0)));
  AssertEquals(4, MirDropDeadValues(M.Func(0)));
  AssertEquals(Norm('''
    func @F(%0: ptr): i64 {
      slot $tmp 16 8
    entry:
      %4 = load i64, %0, 16
      store i64 %4, $tmp, 8
      br next
    next:
      %6 = load i64, $tmp, 8
      store i64 %6, @Count
      store i64 0, $tmp
      ret i64 %6
    }
    '''), Norm(MirFunctionText(M.Func(0))));
  AssertEquals('', Norm(MirVerifyModule(M).Text));
  M.Free();
end;

procedure TMirIrTests.TestSumIsNotFoldedOnceItsRegisterIsAssignedAgain;
var
  M: TMirModule;
  T: string;
begin
  { %2 is %0 + 8 as %0 was; in another block nothing is known of it }
  M := ParseMirModule('''
    func @F(%0: ptr, %1: ptr): i64 {
    entry:
      %2 = add ptr %0, 8
      %0 = copy ptr %1
      %3 = load i64, %2
      %4 = add ptr %1, 8
      br next
    next:
      %5 = load i64, %4
      %6 = add i64 %3, %5
      ret i64 %6
    }
    ''');
  AssertEquals(0, MirFoldAddresses(M.Func(0)));
  AssertEquals(0, MirDropDeadValues(M.Func(0)));
  T := MirFunctionText(M.Func(0));
  AssertTrue('the load reads through the sum', Pos('%3 = load i64, %2', T) >= 0);
  M.Free();
end;

procedure TMirIrTests.TestConditionWithAndBranchesOnEachPart;
var
  M: TMirModule;
begin
  M := ParseMirModule('''
    func @F(%0: i64, %1: i64): i64 {
    entry:
      %5 = copy i64 0
      %2 = icmp sgt i64 %0, 0
      %3 = copy i8 %2
      condbr %3, rhs, sc
    rhs:
      %4 = icmp slt i64 %1, 9
      %3 = copy i8 %4
      br sc
    sc:
      condbr %3, then, endif
    then:
      %5 = copy i64 1
      br endif
    endif:
      br exit
    exit:
      ret i64 %5
    }
    ''');
  MirOptimise(M.Func(0));
  { each part branches on its own comparison, straight to where the whole
    condition would have sent it; the register that carried the result and
    the block that tested it are gone }
  AssertEquals(Norm('''
    func @F(%0: i64, %1: i64): i64 {
    entry:
      %5 = copy i64 0
      %2 = icmp sgt i64 %0, 0
      condbr %2, rhs, exit
    rhs:
      %4 = icmp slt i64 %1, 9
      condbr %4, then, exit
    then:
      %5 = copy i64 1
      br exit
    exit:
      ret i64 %5
    }
    '''), Norm(MirFunctionText(M.Func(0))));
  AssertEquals('', Norm(MirVerifyModule(M).Text));
  M.Free();
end;

procedure TMirIrTests.TestBranchOnANegation;
var
  M: TMirModule;
begin
  M := ParseMirModule('''
    func @G(%0: ptr, %5: i64): i64 {
    entry:
      %1 = call i8 @Ok(ptr %0)
      %2 = xor i8 %1, 1
      condbr %2, no, yes
    no:
      %3 = copy i64 0
      br exit
    yes:
      %6 = icmp eq i64 %5, 3
      %7 = xor i8 %6, 1
      condbr %7, no, one
    one:
      %3 = copy i64 1
      br exit
    exit:
      ret i64 %3
    }
    ''');
  MirOptimise(M.Func(0));
  { not of a value that may be anything: it is not 1.  Not of a comparison:
    the opposite comparison }
  AssertEquals(Norm('''
    func @G(%0: ptr, %5: i64): i64 {
    entry:
      %1 = call i8 @Ok(ptr %0)
      %2 = icmp ne i8 %1, 1
      condbr %2, no, yes
    no:
      %3 = copy i64 0
      br exit
    yes:
      %6 = icmp ne i64 %5, 3
      condbr %6, no, one
    one:
      %3 = copy i64 1
      br exit
    exit:
      ret i64 %3
    }
    '''), Norm(MirFunctionText(M.Func(0))));
  AssertEquals('', Norm(MirVerifyModule(M).Text));
  M.Free();
end;

procedure TMirIrTests.TestConstantsAndCopiesAreReadThrough;
var
  M: TMirModule;
begin
  { %1 is -1 wherever it is read, %3 is the parameter; the 32 bits of -1
    are what the register would hold }
  M := ParseMirModule('''
    func @F(%0: i64): i64 {
      slot $v 8 8
    entry:
      %1 = copy i64 -1
      %2 = trunc i64 %1 to i32
      store i32 %2, $v
      %3 = copy i64 %0
      %4 = add i64 %3, %1
      %6 = symaddr @Text
      %7 = add ptr %6, 24
      call void @G(ptr %7)
      br next
    next:
      %5 = add i64 %4, %1
      ret i64 %5
    }
    ''');
  MirOptimise(M.Func(0));
  AssertEquals(Norm('''
    func @F(%0: i64): i64 {
      slot $v 8 8
    entry:
      store i32 4294967295, $v
      %4 = add i64 %0, -1
      %7 = symaddr @Text, 24
      call void @G(ptr %7)
      br next
    next:
      %5 = add i64 %4, -1
      ret i64 %5
    }
    '''), Norm(MirFunctionText(M.Func(0))));
  AssertEquals('', Norm(MirVerifyModule(M).Text));
  M.Free();
end;

procedure TMirIrTests.TestLoadIsNotRepeatedUntilSomethingMayChangeIt;
var
  M: TMirModule;
begin
  { the store through %1 may change what %0 points at; nothing but this
    function reaches $t }
  M := ParseMirModule('''
    func @F(%0: ptr, %1: ptr): i64 {
      slot $t 8 8
    entry:
      %2 = load i64, %0, 8
      %3 = load i64, %0, 8
      store i64 %2, $t
      %4 = load i64, %0, 8
      store i64 %3, %1
      %5 = load i64, %0, 8
      %6 = load i64, $t
      call void @G()
      %7 = load i64, $t
      %8 = load i64, %0, 8
      %9 = add i64 %4, %5
      %10 = add i64 %9, %6
      %11 = add i64 %10, %7
      %12 = add i64 %11, %8
      ret i64 %12
    }
    ''');
  MirOptimise(M.Func(0));
  AssertEquals(Norm('''
    func @F(%0: ptr, %1: ptr): i64 {
      slot $t 8 8
    entry:
      %2 = load i64, %0, 8
      store i64 %2, $t
      store i64 %2, %1
      %5 = load i64, %0, 8
      call void @G()
      %8 = load i64, %0, 8
      %9 = add i64 %2, %5
      %10 = add i64 %9, %2
      %11 = add i64 %10, %2
      %12 = add i64 %11, %8
      ret i64 %12
    }
    '''), Norm(MirFunctionText(M.Func(0))));
  M.Free();
end;

procedure TMirIrTests.TestSlotWhoseAddressIsTakenIsForgottenAtACall;
var
  M: TMirModule;
  T: string;
begin
  M := ParseMirModule('''
    func @F(%0: i64): i64 {
      slot $t 8 8
    entry:
      %1 = slotaddr $t
      store i64 %0, $t
      call void @G(ptr %1)
      %2 = load i64, $t
      ret i64 %2
    }
    ''');
  MirOptimise(M.Func(0));
  T := MirFunctionText(M.Func(0));
  AssertTrue('the slot is read again', Pos('%2 = load i64, $t', T) >= 0);
  M.Free();
end;

procedure TMirIrTests.TestFloatInstructionsRoundTrip;
const
  SRC = '''
    func @F(%0: f64, %1: i64): i64 {
    entry:
      %2 = fconst f64 -1.5E+3
      %3 = sitofp i64 %1 to f64
      %4 = fmul f64 %0, %3
      %5 = fcmp slt f64 %4, %2
      %6 = fpround f64 %4 to i64
      %7 = fptosi f64 %4 to i64
      %8 = add i64 %6, %7
      ret i64 %8
    }
    ''';
var
  M: TMirModule;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  AssertEquals('', Errors(SRC));
  M.Free();
end;

{ A result of two words, each an integer or a float: the call's second
  word is read by callhi at its type, and ret names the second's type when
  it is not the first's. }
procedure TMirIrTests.TestTwoWordResultsOfEitherClassRoundTrip;
const
  SRC = '''
    func @II(%0: i64): i64 {
    entry:
      %1 = call i64 @G(i64 %0)
      %2 = callhi
      ret i64 %1, %2
    }

    func @FF(%0: f64): f64 {
    entry:
      %1 = call f64 @G(f64 %0)
      %2 = callhi f64
      ret f64 %1, %2
    }

    func @IF(%0: f64): i64 {
    entry:
      %1 = call i64 @G(f64 %0)
      %2 = callhi f64
      ret i64 %1, f64 %2
    }

    func @FI(%0: i64): f64 {
    entry:
      %1 = call f64 @G(i64 %0)
      %2 = callhi
      ret f64 %1, i64 %2
    }
    ''';
var
  M: TMirModule;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  M.Free();
end;

procedure TMirIrTests.TestSecondWordMustFollowACall;
begin
  AssertRejects('func @F, block entry: callhi does not follow a call that returns i64 or f64', '''
    func @F(%0: i64): i64 {
    entry:
      %1 = call i64 @G(i64 %0)
      %2 = add i64 %1, %0
      %3 = callhi f64
      ret i64 %2
    }
    ''');
end;

{ A weak reference's word: a managed slot that counts nothing, written and
  cleared only by the runtime. }
procedure TMirIrTests.TestWeakSlotRoundTrips;
const
  SRC = '''
    func @Watch(%0: ptr): void {
      slot $w 8 8 managed weak
    entry:
      %1 = slotaddr $w
      call void @_WeakAssign(ptr %1, ptr %0)
      br exit
    exit:
      %2 = slotaddr $w
      call void @_WeakClear(ptr %2)
      ret void
    }
    ''';
var
  M: TMirModule;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  AssertTrue('the slot is managed', M.Func(0).FindSlot('w').Managed);
  AssertTrue('and weak', M.Func(0).FindSlot('w').ArcKind = akWeak);
  AssertEquals('', Errors(SRC));
  M.Free();
end;

procedure TMirIrTests.TestLineMarkerRoundTrips;
const
  SRC = '''
    func @F(%0: i64): i64 {
    entry:
      line 12
      %1 = add i64 %0, 1
      line 13
      ret i64 %1
    }
    ''';
var
  M: TMirModule;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  AssertEquals('', Errors(SRC));
  M.Free();
end;

procedure TMirIrTests.TestTryNeedsAnExceptionFrameSlot;
begin
  AssertRejects('func @F, block entry: try needs an unmanaged slot of 512 bytes aligned to 16, not $b', '''
    func @F(): void {
      slot $b 64 8
    entry:
      try $b, body, caught
    body:
      call void @_PopExcFrame()
      br done
    caught:
      br done
    done:
      ret void
    }
    ''');
end;

procedure TMirIrTests.TestRegisterAssignedInATryBodyIsNotAssignedInItsHandler;
begin
  AssertRejects('func @F, block caught: register %0 may be used before it is assigned', '''
    func @F(): i64 {
      slot $b 512 16
    entry:
      try $b, body, caught
    body:
      %0 = copy i64 1
      call void @_PopExcFrame()
      ret i64 %0
    caught:
      ret i64 %0
    }
    ''');
end;

procedure TMirIrTests.TestRecordSlotRoundTrips;
const
  SRC = '''
    func @Keep(%0: ptr): void {
      slot $r 24 8 fields string 0 class 16
    entry:
      %1 = slotaddr $r
      store ptr %0, %1
      br exit
    exit:
      ret void
    }
    ''';
var
  M: TMirModule;
  K: TMirArcKind;
  Ofs: Int;
begin
  M := ParseMirModule(SRC);
  AssertEquals(Norm(SRC), Norm(MirModuleText(M)));
  AssertEquals('string 0 class 16', M.Func(0).FindSlot('r').Fields);
  AssertEquals(2, MirFieldCount(M.Func(0).FindSlot('r').Fields));
  AssertTrue('the second reference', MirFieldAt(M.Func(0).FindSlot('r').Fields, 1, K, Ofs));
  AssertTrue('is an object', K = akClass);
  AssertEquals(16, Ofs);
  AssertEquals('', Errors(SRC));
  M.Free();
end;

procedure TMirIrTests.TestRecordSlotListsReferencesItCanHold;
begin
  AssertRejects('func @F: record slot $r lists a reference it cannot hold', '''
    func @F(): void {
      slot $r 16 8 fields string 12
    entry:
      ret void
    }
    ''');
end;

procedure TMirIrTests.TestManagedSlotMustHoldOneReference;
begin
  AssertRejects('func @F: managed slot $s must be 8 bytes, aligned to 8', '''
    func @F(): void {
      slot $s 16 8 managed string
    entry:
      ret void
    }
    ''');
end;

procedure TMirIrTests.TestFunctionWithManagedSlotsReturnsFromItsLastBlock;
begin
  AssertRejects('func @F, block early: a function with managed slots returns only from its last block', '''
    func @F(%0: i8): void {
      slot $s 8 8 managed class
    entry:
      condbr %0, early, exit
    early:
      ret void
    exit:
      ret void
    }
    ''');
end;

initialization
  RegisterTest(TMirIrTests);

end.
