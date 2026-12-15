{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit Mir.Splice.Tests;

{ The routine splicer and the unwind table it rewrites, on a small assembly
  text shaped like the upstream backend's output. }

interface

uses
  blaise.testing;

type
  TMirSpliceTests = class(TTestCase)
  private
    function Lines(const ALines: array of string): string;
    function Source: string;
    function Table(const AText: string): string;
    function Words(const AWords: array of string): string;
  published
    procedure TestRoutinesAndTheirPlaceInTheTable;
    procedure TestTextIsUnchangedWhenNothingIsReplaced;
    procedure TestBodyOfAListedRoutineNeedsARecord;
    procedure TestReplacedBodyKeepsTheUnwindLabels;
    procedure TestNewRecordIsAddedInTextOrder;
    procedure TestRecordIsDroppedWhenTheNewBodyOwnsNothing;
    procedure TestRecordIsExchanged;
  end;

implementation

uses
  SysUtils, Classes, mir.splice, mir.unwind;

function TMirSpliceTests.Source: string;
begin
  Result := Lines(['.text', '.globl A', 'A:', '.Lunw_s0:', #9'ret', '.Lunw_e1:',
      '.type A, @function',
      '.text', '.globl B', 'B:', '.Lunw_s2:', #9'nop', '.Lunw_c3:', #9'nop', '.Lexit0:',
      #9'ret', '.Lunw_e4:', '.type B, @function',
      '.text', 'C:', '.Lunw_s5:', '.Lunw_c6:', '.Lunw_rl7:', '.Lunw_rh8:', '.Lexit1:',
      #9'ret', '.Lunw_e9:', '.type C, @function',
      #9'.section blaise_unwind,"aw",@progbits', #9'.balign 8']) +
    Words(['827807042', '128', 'Q.Lunw_s0', '.Lunw_hi10 - .Lunw_s0', '2', '0', '2',
      '.Lunw_s2 - .Lunw_s0', '.Lunw_e4 - .Lunw_s2', '.Lunw_c3 - .Lunw_s2', '.Lexit0 - .Lunw_s2',
      '0', '0', '2', '0',
      '.Lunw_s5 - .Lunw_s0', '.Lunw_e9 - .Lunw_s5', '.Lunw_c6 - .Lunw_s5', '.Lexit1 - .Lunw_s5',
      '2', '0', '0', '1',
      '-8', '1', '-16', '2',
      '.Lunw_rl7 - .Lunw_s5', '.Lunw_rh8 - .Lunw_s5', '-24', '2']) +
    Lines(['.text', '.Lunw_hi10:']);
end;

function TMirSpliceTests.Lines(const ALines: array of string): string;
var
  I: Int;
begin
  Result := '';
  for I := 0 to Length(ALines) - 1 do
    Result := Result + ALines[I] + LineEnding;
end;

{ One data word a line; a word starting with Q is a quad. }
function TMirSpliceTests.Words(const AWords: array of string): string;
var
  I: Int;
begin
  Result := '';
  for I := 0 to Length(AWords) - 1 do
    if Copy(AWords[I], 0, 1) = 'Q' then
      Result := Result + #9'.quad ' + Copy(AWords[I], 1, Length(AWords[I])) + LineEnding
    else
      Result := Result + #9'.long ' + AWords[I] + LineEnding;
end;

function TMirSpliceTests.Table(const AText: string): string;
var
  A, Z: Int;
begin
  A := Pos(#9'.long 827807042', AText);
  Z := Pos('.Lunw_hi10:', AText);
  Result := Copy(AText, A, Z - A - Length('.text' + LineEnding));
end;

procedure TMirSpliceTests.TestRoutinesAndTheirPlaceInTheTable;
var
  M: TAsmModule;
begin
  M := TAsmModule.Create(Source());
  AssertEquals(3, M.RoutineCount());
  AssertFalse('A is not in the table', M.Find('A').InUnwindTable);
  AssertTrue('B is in the table', M.Find('B').InUnwindTable);
  AssertTrue('C is in the table', M.Find('C').InUnwindTable);
  AssertEquals('.Lunw_s5', M.Find('C').StartLbl);
  AssertEquals('.Lunw_e9', M.Find('C').EndLbl);
  M.Free();
end;

procedure TMirSpliceTests.TestTextIsUnchangedWhenNothingIsReplaced;
var
  M: TAsmModule;
begin
  M := TAsmModule.Create(Source());
  AssertEquals(Source(), M.Text());
  M.Free();
end;

procedure TMirSpliceTests.TestBodyOfAListedRoutineNeedsARecord;
var
  M: TAsmModule;
  Body: TStringList;
  Refused: Boolean;
begin
  M := TAsmModule.Create(Source());
  Body := TStringList.Create();
  Body.Add(#9'ret');
  Refused := False;
  try
    M.ReplaceBody('B', Body);
  except
    on E: ESpliceError do
      Refused := True;
  end;
  AssertTrue('a listed routine is refused', Refused);
  Body.Free();
  M.Free();
end;

procedure TMirSpliceTests.TestReplacedBodyKeepsTheUnwindLabels;
var
  M: TAsmModule;
  Body: TStringList;
begin
  M := TAsmModule.Create(Source());
  Body := TStringList.Create();
  Body.Add(#9'hlt');
  M.ReplaceBody('A', Body);
  AssertContains('A:' + LineEnding + '.Lunw_s0:' + LineEnding + #9'hlt' + LineEnding +
    '.Lunw_e1:' + LineEnding + '.type A, @function', M.Text());
  Body.Free();
  M.Free();
end;

procedure TMirSpliceTests.TestNewRecordIsAddedInTextOrder;
var
  M: TAsmModule;
  Body: TStringList;
  U: TUnwRoutine;
begin
  M := TAsmModule.Create(Source());
  Body := TStringList.Create();
  Body.Add('.Lnew_c:');
  Body.Add('.Lnew_x:');
  Body.Add(#9'ret');
  U := TUnwRoutine.Create();
  U.CovLoLbl := '.Lnew_c';
  U.CovHiLbl := '.Lnew_x';
  U.AddSlot(-8, UNW_SHAPE_CLASS);
  M.ReplaceRoutine('A', Body, U);
  AssertEquals(Words(['827807042', '168', 'Q.Lunw_s0', '.Lunw_hi10 - .Lunw_s0', '3', '0', '3',
    '.Lunw_s0 - .Lunw_s0', '.Lunw_e1 - .Lunw_s0', '.Lnew_c - .Lunw_s0', '.Lnew_x - .Lunw_s0',
    '0', '0', '1', '0',
    '.Lunw_s2 - .Lunw_s0', '.Lunw_e4 - .Lunw_s2', '.Lunw_c3 - .Lunw_s2', '.Lexit0 - .Lunw_s2',
    '1', '0', '2', '0',
    '.Lunw_s5 - .Lunw_s0', '.Lunw_e9 - .Lunw_s5', '.Lunw_c6 - .Lunw_s5', '.Lexit1 - .Lunw_s5',
    '3', '0', '0', '1',
    '-8', '2', '-8', '1', '-16', '2',
    '.Lunw_rl7 - .Lunw_s5', '.Lunw_rh8 - .Lunw_s5', '-24', '2']), Table(M.Text()));
  Body.Free();
  M.Free();
end;

procedure TMirSpliceTests.TestRecordIsDroppedWhenTheNewBodyOwnsNothing;
var
  M: TAsmModule;
  Body: TStringList;
begin
  M := TAsmModule.Create(Source());
  Body := TStringList.Create();
  Body.Add(#9'ret');
  M.ReplaceRoutine('B', Body, TUnwRoutine.Create());
  AssertEquals(Words(['827807042', '80', 'Q.Lunw_s0', '.Lunw_hi10 - .Lunw_s0', '1', '0', '0',
    '.Lunw_s5 - .Lunw_s0', '.Lunw_e9 - .Lunw_s5', '.Lunw_c6 - .Lunw_s5', '.Lexit1 - .Lunw_s5',
    '0', '0', '0', '1',
    '.Lunw_rl7 - .Lunw_s5', '.Lunw_rh8 - .Lunw_s5', '-24', '2']), Table(M.Text()));
  Body.Free();
  M.Free();
end;

procedure TMirSpliceTests.TestRecordIsExchanged;
var
  M: TAsmModule;
  Body: TStringList;
  U: TUnwRoutine;
begin
  M := TAsmModule.Create(Source());
  Body := TStringList.Create();
  Body.Add('.Lnew_c:');
  Body.Add('.Lnew_x:');
  Body.Add(#9'ret');
  U := TUnwRoutine.Create();
  U.CovLoLbl := '.Lnew_c';
  U.CovHiLbl := '.Lnew_x';
  U.AddSlot(-40, UNW_SHAPE_STRING);
  M.ReplaceRoutine('C', Body, U);
  AssertEquals(Words(['827807042', '120', 'Q.Lunw_s0', '.Lunw_hi10 - .Lunw_s0', '2', '0', '3',
    '.Lunw_s2 - .Lunw_s0', '.Lunw_e4 - .Lunw_s2', '.Lunw_c3 - .Lunw_s2', '.Lexit0 - .Lunw_s2',
    '0', '0', '2', '0',
    '.Lunw_s5 - .Lunw_s0', '.Lunw_e9 - .Lunw_s5', '.Lnew_c - .Lunw_s5', '.Lnew_x - .Lunw_s5',
    '2', '0', '1', '0',
    '-8', '1', '-16', '2', '-40', '1']), Table(M.Text()));
  Body.Free();
  M.Free();
end;

initialization
  RegisterTest(TMirSpliceTests);

end.
