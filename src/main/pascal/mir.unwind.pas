{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.unwind;

(* The exception unwind table of one object, as upstream writes it in the
  blaise_unwind section (upstream's uUnwindFacts.pas and
  docs/exception-unwind-cleanup-design.adoc, "Table format"): what each
  routine's frame owns, so that the runtime can release it when an exception
  unwinds past the frame.

  A routine whose body is replaced gets a new record here, because the table
  names labels inside the body and frame offsets of its managed slots.  The
  block is read from the assembly text, the records of the replaced routines
  are exchanged, and the block is written again with its counts and indexes
  recomputed.  The words of the records that stay are kept as written.

      header   magic, bytes, anchor, text length, routines, pointers, slots
      pointers one quad each
      routines start, length, coverage low and high, first slot, first
               range, slots, ranges
      slots    location, shape
      ranges   low, high, location, shape *)

interface

uses
  Classes, SysUtils, contnrs;

const
  UNW_MAGIC_TEXT = '827807042';     { 'BUW1' }
  UNW_SHAPE_STRING = 1;
  UNW_SHAPE_CLASS = 2;
  UNW_SHAPE_DYNARRAY = 4;
  UNW_SHAPE_WEAK = 6;               { a weak reference: _WeakClear }

type
  EUnwindTable = class(Exception);

  { A slot or a range, as the words the table holds for it. }
  TUnwEntry = class
  public
    LoLbl, HiLbl: string;       { a range's labels; empty for a slot }
    Loc: string;
    Shape: string;              { kind, flags and aux in one word }
  end;

  TUnwRoutine = class
  public
    StartLbl, EndLbl, CovLoLbl, CovHiLbl: string;
    Slots: TObjectList;         { owned TUnwEntry }
    Ranges: TObjectList;        { owned TUnwEntry }
    constructor Create;
    destructor Destroy; override;
    procedure AddSlot(ALoc, AShape: Int);
    { Owns nothing: the runtime needs no record for it. }
    function IsEmpty: Boolean;
  end;

  TUnwBlock = class
  private
    FWord: string;              { the 32-bit data directive }
  public
    FirstLine, LastLine: Int;   { the block's words in the text it was read from }
    Anchor, TextLen: string;
    Ptrs: TStringList;
    Routines: TObjectList;      { owned TUnwRoutine, in the order of the text }
    { ASectionLine is the line of the '.section blaise_unwind' directive. }
    constructor Create(ALines: TStringList; ASectionLine: Int);
    { A table read from no text: AAnchor labels the start of the code and
      ATextLen is the expression for its length. }
    constructor CreateOwn(const AAnchor, ATextLen: string);
    destructor Destroy; override;
    { The block's words for ARoutines, which must be in the order of the text. }
    procedure Write(ARoutines: TObjectList; AOut: TStringList);
  end;

implementation

constructor TUnwRoutine.Create;
begin
  Slots := TObjectList.Create(True);
  Ranges := TObjectList.Create(True);
end;

destructor TUnwRoutine.Destroy;
begin
  Ranges.Free();
  Slots.Free();
  inherited Destroy();
end;

procedure TUnwRoutine.AddSlot(ALoc, AShape: Int);
var
  E: TUnwEntry;
begin
  E := TUnwEntry.Create();
  E.Loc := IntToStr(ALoc);
  E.Shape := IntToStr(AShape);
  Slots.Add(E);
end;

function TUnwRoutine.IsEmpty: Boolean;
begin
  Result := (Slots.Count = 0) and (Ranges.Count = 0);
end;

{ '.long A - B' gives '.long' and 'A - B'. }
procedure SplitWord(const ALine: string; out ADirective, AOperand: string);
var
  L: string;
  P: Int;
begin
  L := Trim(ALine);
  P := Pos(' ', L);
  if P < 0 then
    raise EUnwindTable.Create('unwind table: not a data word: ' + L);
  ADirective := Copy(L, 0, P);
  AOperand := Trim(Copy(L, P + 1, Length(L)));
end;

function Operand(ALines: TStringList; AIndex: Int): string;
var
  D: string;
begin
  if AIndex >= ALines.Count then
    raise EUnwindTable.Create('unwind table: the block is cut short');
  SplitWord(ALines.Strings[AIndex], D, Result);
  if (D <> '.long') and (D <> '.word') and (D <> '.quad') and (D <> '.4byte') then
    raise EUnwindTable.Create('unwind table: unexpected ' + D);
end;

{ The label a difference 'L - Base' starts with. }
function FirstLabel(const AOperand: string): string;
var
  P: Int;
begin
  P := Pos(' - ', AOperand);
  if P < 0 then
    raise EUnwindTable.Create('unwind table: expected a label difference, found ' + AOperand);
  Result := Copy(AOperand, 0, P);
end;

function Number(const AOperand: string): Int;
begin
  Result := StrToInt(AOperand);
end;

constructor TUnwBlock.CreateOwn(const AAnchor, ATextLen: string);
begin
  Ptrs := TStringList.Create();
  Routines := TObjectList.Create(True);
  FWord := '.long';
  Anchor := AAnchor;
  TextLen := ATextLen;
end;

constructor TUnwBlock.Create(ALines: TStringList; ASectionLine: Int);
var
  I, J, K, NR, NP, NS: Int;
  D, Op: string;
  R: TUnwRoutine;
  E: TUnwEntry;
  NSlots, NRanges: array of Int;
begin
  Ptrs := TStringList.Create();
  Routines := TObjectList.Create(True);
  I := ASectionLine + 1;
  while (I < ALines.Count) and (Copy(Trim(ALines.Strings[I]), 0, 7) = '.balign') do
    Inc(I);
  FirstLine := I;
  if I >= ALines.Count then
    raise EUnwindTable.Create('unwind table: the section is empty');
  SplitWord(ALines.Strings[I], FWord, Op);
  if Op <> UNW_MAGIC_TEXT then
    raise EUnwindTable.Create('unwind table: unknown format ' + Op);
  Anchor := Operand(ALines, I + 2);
  TextLen := Operand(ALines, I + 3);
  NR := Number(Operand(ALines, I + 4));
  NP := Number(Operand(ALines, I + 5));
  NS := Number(Operand(ALines, I + 6));
  I := I + 7;
  for J := 0 to NP - 1 do
  begin
    Ptrs.Add(Operand(ALines, I));
    Inc(I);
  end;
  SetLength(NSlots, NR);
  SetLength(NRanges, NR);
  for J := 0 to NR - 1 do
  begin
    R := TUnwRoutine.Create();
    Routines.Add(R);
    R.StartLbl := FirstLabel(Operand(ALines, I));
    R.EndLbl := FirstLabel(Operand(ALines, I + 1));
    R.CovLoLbl := FirstLabel(Operand(ALines, I + 2));
    R.CovHiLbl := FirstLabel(Operand(ALines, I + 3));
    NSlots[J] := Number(Operand(ALines, I + 6));
    NRanges[J] := Number(Operand(ALines, I + 7));
    NS := NS - NSlots[J];
    I := I + 8;
  end;
  if NS <> 0 then
    raise EUnwindTable.Create('unwind table: the slot counts do not add up');
  for J := 0 to NR - 1 do
    for K := 0 to NSlots[J] - 1 do
    begin
      E := TUnwEntry.Create();
      TUnwRoutine(Routines.Items[J]).Slots.Add(E);
      E.Loc := Operand(ALines, I);
      E.Shape := Operand(ALines, I + 1);
      I := I + 2;
    end;
  for J := 0 to NR - 1 do
    for K := 0 to NRanges[J] - 1 do
    begin
      E := TUnwEntry.Create();
      TUnwRoutine(Routines.Items[J]).Ranges.Add(E);
      E.LoLbl := FirstLabel(Operand(ALines, I));
      E.HiLbl := FirstLabel(Operand(ALines, I + 1));
      E.Loc := Operand(ALines, I + 2);
      E.Shape := Operand(ALines, I + 3);
      I := I + 4;
    end;
  LastLine := I - 1;
end;

destructor TUnwBlock.Destroy;
begin
  Routines.Free();
  Ptrs.Free();
  inherited Destroy();
end;

procedure TUnwBlock.Write(ARoutines: TObjectList; AOut: TStringList);
var
  I, J, NSlots, NRanges, FirstSlot, FirstRange: Int;
  R: TUnwRoutine;
  E: TUnwEntry;

  procedure W(const AOperand: string);
  begin
    AOut.Add(#9 + FWord + ' ' + AOperand);
  end;

begin
  NSlots := 0;
  NRanges := 0;
  for I := 0 to ARoutines.Count - 1 do
  begin
    NSlots := NSlots + TUnwRoutine(ARoutines.Items[I]).Slots.Count;
    NRanges := NRanges + TUnwRoutine(ARoutines.Items[I]).Ranges.Count;
  end;
  W(UNW_MAGIC_TEXT);
  W(IntToStr(32 + Ptrs.Count * 8 + ARoutines.Count * 32 + NSlots * 8 + NRanges * 16));
  AOut.Add(#9'.quad ' + Anchor);
  W(TextLen);
  W(IntToStr(ARoutines.Count));
  W(IntToStr(Ptrs.Count));
  W(IntToStr(NSlots));
  for I := 0 to Ptrs.Count - 1 do
    AOut.Add(#9'.quad ' + Ptrs.Strings[I]);
  FirstSlot := 0;
  FirstRange := 0;
  for I := 0 to ARoutines.Count - 1 do
  begin
    R := TUnwRoutine(ARoutines.Items[I]);
    W(R.StartLbl + ' - ' + Anchor);
    W(R.EndLbl + ' - ' + R.StartLbl);
    W(R.CovLoLbl + ' - ' + R.StartLbl);
    W(R.CovHiLbl + ' - ' + R.StartLbl);
    W(IntToStr(FirstSlot));
    W(IntToStr(FirstRange));
    W(IntToStr(R.Slots.Count));
    W(IntToStr(R.Ranges.Count));
    FirstSlot := FirstSlot + R.Slots.Count;
    FirstRange := FirstRange + R.Ranges.Count;
  end;
  for I := 0 to ARoutines.Count - 1 do
  begin
    R := TUnwRoutine(ARoutines.Items[I]);
    for J := 0 to R.Slots.Count - 1 do
    begin
      E := TUnwEntry(R.Slots.Items[J]);
      W(E.Loc);
      W(E.Shape);
    end;
  end;
  for I := 0 to ARoutines.Count - 1 do
  begin
    R := TUnwRoutine(ARoutines.Items[I]);
    for J := 0 to R.Ranges.Count - 1 do
    begin
      E := TUnwEntry(R.Ranges.Items[J]);
      W(E.LoLbl + ' - ' + R.StartLbl);
      W(E.HiLbl + ' - ' + R.StartLbl);
      W(E.Loc);
      W(E.Shape);
    end;
  end;
end;

end.
