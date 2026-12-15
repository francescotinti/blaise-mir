{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.splice;

{ Routine-level view of the assembly text the upstream native backend emits,
  and replacement of one routine's body.

  A routine is the block

      .text
      .globl Name          (or .weak Name; both lines may be absent)
      Name:
        ...
      .type Name, @function

  The upstream unwind table (section blaise_unwind) names labels that live
  inside routine bodies: the .Lunw_s label after the entry label and the
  .Lunw_e label before the .type line of EVERY routine it lists, plus the
  .Lunw_c and .Lexit labels and frame offsets of the managed slots.  A routine
  whose .Lunw_e or .Lunw_c label the table references is marked
  InUnwindTable; ReplaceBody refuses it, because a new body would have to
  keep those labels and the same frame offsets.  For the others the
  .Lunw_s and .Lunw_e lines are kept around the new body, since the table's
  text base may be the first routine's .Lunw_s label. }

interface

uses
  Classes, SysUtils, contnrs;

type
  ESpliceError = class(Exception);

  TAsmRoutine = class
  public
    Name: string;
    FirstLine: Int;          { the '.text' line }
    LabelLine: Int;          { the 'Name:' line }
    LastLine: Int;           { the '.type Name, @function' line }
    InUnwindTable: Boolean;
  end;

  TAsmModule = class
  private
    FLines: TStringList;
    FRoutines: TObjectList;
    procedure Scan;
    function UnwindRefs: TStringList;
  public
    constructor Create(const AText: string);
    destructor Destroy; override;
    function RoutineCount: Int;
    function Routine(AIndex: Int): TAsmRoutine;
    function Find(const AName: string): TAsmRoutine;
    { Replace everything between the entry label and the .type line with
      ABody, keeping the routine's .Lunw_s and .Lunw_e lines. }
    procedure ReplaceBody(const AName: string; ABody: TStringList);
    function Text: string;
  end;

implementation

function IsLabelLine(const ALine, APrefix: string): Boolean;
begin
  Result := (Length(ALine) > Length(APrefix) + 1)
    and (Copy(ALine, 0, Length(APrefix)) = APrefix)
    and (Copy(ALine, Length(ALine) - 1, 1) = ':');
end;

constructor TAsmModule.Create(const AText: string);
begin
  FLines := TStringList.Create();
  FLines.Text := AText;
  FRoutines := TObjectList.Create(True);
  Scan();
end;

destructor TAsmModule.Destroy;
begin
  FRoutines.Free();
  FLines.Free();
  inherited Destroy();
end;

{ Every label the unwind section mentions, one per entry. }
function TAsmModule.UnwindRefs: TStringList;
var
  I, P, Q: Int;
  InUnw: Boolean;
  L: string;
begin
  Result := TStringList.Create();
  InUnw := False;
  for I := 0 to FLines.Count - 1 do
  begin
    L := Trim(FLines.Strings[I]);
    if Copy(L, 0, 8) = '.section' then
      InUnw := Pos('blaise_unwind', L) >= 0
    else if (L = '.text') or (L = '.data') then
      InUnw := False
    else if InUnw then
    begin
      P := Pos('.L', L);
      while P >= 0 do
      begin
        Q := P;
        while (Q < Length(L)) and (Copy(L, Q, 1) <> ' ') do
          Inc(Q);
        Result.Add(Copy(L, P, Q - P));
        L := Copy(L, Q, Length(L));
        P := Pos('.L', L);
      end;
    end;
  end;
end;

procedure TAsmModule.Scan;
var
  I, J, Prev: Int;
  Name, L, Lbl: string;
  R: TAsmRoutine;
  Refs: TStringList;
begin
  FRoutines.Clear();
  Refs := UnwindRefs();
  Refs.Sorted := True;
  try
    { A routine ends at its '.type Name, @function' line; its entry label is
      the nearest 'Name:' line above, after the previous routine's end. }
    Prev := -1;
    for I := 0 to FLines.Count - 1 do
    begin
      L := FLines.Strings[I];
      if (Copy(L, 0, 6) <> '.type ') or
         (Copy(L, Length(L) - 11, 11) <> ', @function') then
        Continue;
      Name := Copy(L, 6, Length(L) - 17);
      J := I - 1;
      while (J > Prev) and (FLines.Strings[J] <> Name + ':') do
        Dec(J);
      if J <= Prev then
        raise ESpliceError.Create('No entry label for routine ' + Name);
      R := TAsmRoutine.Create();
      R.Name := Name;
      R.LabelLine := J;
      R.LastLine := I;
      R.FirstLine := J;
      if (J - 1 > Prev) and ((FLines.Strings[J - 1] = '.globl ' + Name) or
         (FLines.Strings[J - 1] = '.weak ' + Name)) then
      begin
        R.FirstLine := J - 1;
        if (J - 2 > Prev) and (FLines.Strings[J - 2] = '.text') then
          R.FirstLine := J - 2;
      end;
      R.InUnwindTable := False;
      for J := R.LabelLine + 1 to I - 1 do
      begin
        Lbl := FLines.Strings[J];
        if IsLabelLine(Lbl, '.Lunw_e') or IsLabelLine(Lbl, '.Lunw_c') then
          if Refs.IndexOf(Copy(Lbl, 0, Length(Lbl) - 1)) >= 0 then
            R.InUnwindTable := True;
      end;
      FRoutines.Add(R);
      Prev := I;
    end;
  finally
    Refs.Free();
  end;
end;

function TAsmModule.RoutineCount: Int;
begin
  Result := FRoutines.Count;
end;

function TAsmModule.Routine(AIndex: Int): TAsmRoutine;
begin
  Result := TAsmRoutine(FRoutines.Items[AIndex]);
end;

function TAsmModule.Find(const AName: string): TAsmRoutine;
var
  I: Int;
begin
  for I := 0 to FRoutines.Count - 1 do
    if TAsmRoutine(FRoutines.Items[I]).Name = AName then
      Exit(TAsmRoutine(FRoutines.Items[I]));
  Result := nil;
end;

procedure TAsmModule.ReplaceBody(const AName: string; ABody: TStringList);
var
  R: TAsmRoutine;
  Fresh: TStringList;
  I: Int;
  StartLbl, EndLbl: string;
begin
  R := Find(AName);
  if R = nil then
    raise ESpliceError.Create('No routine named ' + AName);
  if R.InUnwindTable then
    raise ESpliceError.Create('Routine ' + AName +
      ' has managed frame slots in the unwind table; its body cannot be replaced yet');
  StartLbl := '';
  EndLbl := '';
  if IsLabelLine(FLines.Strings[R.LabelLine + 1], '.Lunw_s') then
    StartLbl := FLines.Strings[R.LabelLine + 1];
  if IsLabelLine(FLines.Strings[R.LastLine - 1], '.Lunw_e') then
    EndLbl := FLines.Strings[R.LastLine - 1];
  Fresh := TStringList.Create();
  try
    for I := 0 to R.LabelLine do
      Fresh.Add(FLines.Strings[I]);
    if StartLbl <> '' then
      Fresh.Add(StartLbl);
    for I := 0 to ABody.Count - 1 do
      Fresh.Add(ABody.Strings[I]);
    if EndLbl <> '' then
      Fresh.Add(EndLbl);
    for I := R.LastLine to FLines.Count - 1 do
      Fresh.Add(FLines.Strings[I]);
    FLines.Clear();
    FLines.AddStrings(Fresh);
  finally
    Fresh.Free();
  end;
  Scan();
end;

function TAsmModule.Text: string;
begin
  Result := FLines.Text;
end;

end.
