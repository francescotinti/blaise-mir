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
  Classes, SysUtils, contnrs, Generics.Collections;

type
  ESpliceError = class(Exception);

  TAsmRoutine = class
  public
    Name: string;
    FirstLine: Int;          { the '.text' line }
    LabelLine: Int;          { the 'Name:' line }
    LastLine: Int;           { the '.type Name, @function' line }
    InUnwindTable: Boolean;
    NewBody: TStringList;    { owned; nil unless the body was replaced }
    destructor Destroy; override;
  end;

  TAsmModule = class
  private
    FLines: TStringList;
    FRoutines: TObjectList;
    FByName: TDictionary<string, TAsmRoutine>;
    procedure Scan;
    function UnwindRefs: TStringList;
  public
    constructor Create(const AText: string);
    destructor Destroy; override;
    function RoutineCount: Int;
    function Routine(AIndex: Int): TAsmRoutine;
    function Find(const AName: string): TAsmRoutine;
    { Replace everything between the entry label and the .type line with a
      copy of ABody, keeping the routine's .Lunw_s and .Lunw_e lines.  Takes
      effect in Text. }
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

destructor TAsmRoutine.Destroy;
begin
  NewBody.Free();
  inherited Destroy();
end;

constructor TAsmModule.Create(const AText: string);
begin
  FLines := TStringList.Create();
  FLines.Text := AText;
  FRoutines := TObjectList.Create(True);
  FByName := TDictionary<string, TAsmRoutine>.Create();
  Scan();
end;

destructor TAsmModule.Destroy;
begin
  FByName.Free();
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
  FByName.Clear();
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
      if not FByName.ContainsKey(Name) then
        FByName.Add(Name, R);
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
begin
  if not FByName.TryGetValue(AName, Result) then
    Result := nil;
end;

procedure TAsmModule.ReplaceBody(const AName: string; ABody: TStringList);
var
  R: TAsmRoutine;
begin
  R := Find(AName);
  if R = nil then
    raise ESpliceError.Create('No routine named ' + AName);
  if R.InUnwindTable then
    raise ESpliceError.Create('Routine ' + AName +
      ' has managed frame slots in the unwind table; its body cannot be replaced yet');
  if R.NewBody = nil then
    R.NewBody := TStringList.Create();
  R.NewBody.Clear();
  R.NewBody.AddStrings(ABody);
end;

function TAsmModule.Text: string;
var
  Fresh: TStringList;
  I, J, K: Int;
  R: TAsmRoutine;
begin
  Fresh := TStringList.Create();
  try
    I := 0;
    for K := 0 to FRoutines.Count - 1 do
    begin
      R := TAsmRoutine(FRoutines.Items[K]);
      if R.NewBody = nil then
        Continue;
      for J := I to R.LabelLine do
        Fresh.Add(FLines.Strings[J]);
      if IsLabelLine(FLines.Strings[R.LabelLine + 1], '.Lunw_s') then
        Fresh.Add(FLines.Strings[R.LabelLine + 1]);
      Fresh.AddStrings(R.NewBody);
      if IsLabelLine(FLines.Strings[R.LastLine - 1], '.Lunw_e') then
        Fresh.Add(FLines.Strings[R.LastLine - 1]);
      I := R.LastLine;
    end;
    if I = 0 then
      Exit(FLines.Text);
    for J := I to FLines.Count - 1 do
      Fresh.Add(FLines.Strings[J]);
    Result := Fresh.Text;
  finally
    Fresh.Free();
  end;
end;

end.
