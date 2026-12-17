{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.splice;

{ Finds the routines in the assembly text the upstream backend generates,
  and replaces the body of chosen ones.

  Upstream emits a routine as

      .text
      .globl Name          (or .weak Name; absent for some internal routines)
      Name:
      .Lunw_s<k>:
        ...body...
      .Lunw_e<k+2>:
      .type Name, @function

  The exception unwind table (section blaise_unwind) refers to labels inside
  routine bodies: the .Lunw_s label after the entry label and the .Lunw_e
  label before the .type line of every routine it lists, plus labels and
  frame offsets of what the frame owns.  The .Lunw_s and .Lunw_e lines are
  therefore kept around a new body, and a routine the table lists
  (InUnwindTable) can only be replaced together with its record in the
  table: ReplaceRoutine takes the new record, ReplaceBody refuses. }

interface

uses
  Classes, SysUtils, StrUtils, contnrs, Generics.Collections, mir.unwind;

type
  ESpliceError = class(Exception);

  TAsmRoutine = class
  public
    Name: string;
    FirstLine: Int;          { the '.text' line }
    LabelLine: Int;          { the 'Name:' line }
    LastLine: Int;           { the '.type Name, @function' line }
    StartLbl, EndLbl: string; { the .Lunw_s and .Lunw_e labels; '' when absent }
    DbgEndLbl: string;        { the .Ldbg_end label of a debug build, or '' }
    InUnwindTable: Boolean;
    Replaced: Boolean;
    NewBody: TStringList;    { owned; nil unless the body was replaced }
    NewUnwind: TUnwRoutine;  { owned; nil when the new body owns nothing }
    OwnBind: string;         { in a module of the program's own: '.globl', '.weak' or '' }
    destructor Destroy; override;
  end;

  TAsmModule = class
  private
    FLines: TStringList;
    FRoutines: TObjectList;
    FByName: TDictionary<string, TAsmRoutine>;
    FUnwind: TUnwBlock;                              { nil when there is no table }
    FOldRecord: TDictionary<string, TUnwRoutine>;    { by start label; not owned }
    FLabels: TDictionary<string, Boolean>;           { every global label; True for a thread variable's }
    FStrings: TDictionary<string, string>;           { pool label by escaped text }
    FReplaced: Int;
    FAdded: TStringList;                             { the lines of the routines added }
    FOwnStrings: TStringList;                        { the pool's values, in the order asked for }
    FOwnIndex: TDictionary<string, Int>;             { a value's place in it }
    FLabelLine: TDictionary<string, Int>;            { the line of every global label }
    FLabelSec: TDictionary<string, string>;          { and the section it is in }
    FLabelOrder: TStringList;                        { the global labels as they come }
    FOwn: Boolean;                                   { no text of upstream's: all is declared }
    FData: TStringList;                              { the data of such a module, sections and all }
    FCode: TStringList;                              { its code that is no routine }
    FImports: TStringList;                           { 'symbol<tab>library' }
    procedure Scan;
    procedure WriteUnwind(AOut: TStringList);
    procedure WriteOwnStrings(AOut: TStringList);
    function OwnText: string;
  public
    constructor Create(const AText: string);
    { A module with no text of upstream's.  Its routines are declared, then
      given their bodies; its data is added block by block.  AUnwind: it
      has an unwind table. }
    constructor CreateOwn(AUnwind: Boolean);
    destructor Destroy; override;
    function IsOwn: Boolean;
    { A routine of such a module, bound with ABind ('.globl', '.weak', '');
      AFramed: an unwinding may have to clean its frame. }
    procedure Declare(const AName, ABind: string; AFramed: Boolean);
    { A label of its data; AThread for one in a thread's storage. }
    procedure DeclareLabel(const AName: string; AThread: Boolean);
    { Lines for the section ASection ('data', 'rodata', 'tbss', 'tdata',
      or 'text' for code that is no routine). }
    procedure AddData(const ASection: string; ALines: TStringList);
    { A routine another library provides. }
    procedure AddImport(const ASymbol, ALib: string);
    { The declared routines that have no body yet, each after a space. }
    function Unfinished: string;
    function RoutineCount: Int;
    function Routine(AIndex: Int): TAsmRoutine;
    function Find(const AName: string): TAsmRoutine;
    { Replace everything between the entry label and the .type line with a
      copy of ABody, keeping the routine's .Lunw_s and .Lunw_e lines.  Takes
      effect in Text.  Refuses a routine the unwind table lists. }
    procedure ReplaceBody(const AName: string; ABody: TStringList);
    { The same, with the routine's new record for the unwind table; the
      module takes ownership of AUnwind.  Its start and end labels are filled
      in here. }
    { Whether the module defines the global label AName. }
    function HasLabel(const AName: string): Boolean;
    { Whether AName labels a thread variable (a place in .tbss or .tdata). }
    function IsThreadLabel(const AName: string): Boolean;
    { The one symbol starting with APrefix whose address upstream's body of
      the routine AName takes; '' when there is none or more than one. }
    function OnlySymbolIn(const AName, APrefix: string): string;
    { The module-level places upstream's body of AName loads into the first
      argument register or takes the address of, in order, each after a
      space: what a routine that only releases gives up. }
    function ReleaseTargets(const AName: string): string;
    { Whether upstream's body of the routine AName names the label ALabel:
      the whole name, not part of a longer one. }
    function RoutineNames(const AName, ALabel: string): Boolean;
    { What the routine __DynElems_<n> named ASym releases in each element:
      the element's size, then the kinds and offsets as TMirSlot.Fields has
      them ('80 string 8 class 64'); '' when its body is not understood. }
    function ElemHookShape(const ASym: string): string;
    { Among the __DynElems_ routines upstream's body of AName names, one
      whose elements have the shape AShape; '' when there is none. }
    function ElemHookWithShape(const AName, AShape: string): string;
    { The pool label of the string literal AValue; '' when upstream emitted none. }
    function StringLabel(const AValue: string): string;
    { The label of a literal of the program's own pool for AValue, which
      gets one the first time it is asked for.  The pool goes after all of
      upstream's text, in upstream's layout: a header a string's routines
      read (capacity, a reference count that says immortal, length), the
      bytes, a zero. }
    function OwnString(const AValue: string): string;
    { What upstream's text gives the label AName, as TDataBlock.Text writes
      a block: the section's name, the alignment and binding lines above
      the label, the label, the indented lines below; '' without the label. }
    function DataBlock(const AName: string): string;
    { The global labels that head no routine, in order.  The caller frees it. }
    function OtherLabels: TStringList;
    { The directive that binds the routine AName in upstream's text:
      '.globl', '.weak', or '' for a routine only this text sees. }
    function HeadOf(const AName: string): string;
    { The lines of upstream's body of the routine AName, each with a line
      end after it. }
    function BodyText(const AName: string): string;
    procedure ReplaceRoutine(const AName: string; ABody: TStringList; AUnwind: TUnwRoutine);
    { A routine upstream's text does not have, put after all of it.  Its
      body owns nothing an unwinding would have to clean. }
    procedure AddRoutine(const AName: string; ABody: TStringList);
    function Text: string;
  end;

{ A string as upstream's backend writes it in an .ascii directive. }
function AsmEscapeString(const AStr: string): string;

implementation

function IsLabelLine(const ALine, APrefix: string): Boolean;
begin
  Result := (Length(ALine) > Length(APrefix) + 1)
    and (Copy(ALine, 0, Length(APrefix)) = APrefix)
    and (Copy(ALine, Length(ALine) - 1, 1) = ':');
end;

destructor TAsmRoutine.Destroy;
begin
  NewUnwind.Free();
  NewBody.Free();
  inherited Destroy();
end;

constructor TAsmModule.CreateOwn(AUnwind: Boolean);
begin
  FOwn := True;
  FLines := TStringList.Create();
  FRoutines := TObjectList.Create(True);
  FByName := TDictionary<string, TAsmRoutine>.Create();
  FOldRecord := TDictionary<string, TUnwRoutine>.Create();
  FLabels := TDictionary<string, Boolean>.Create();
  FStrings := TDictionary<string, string>.Create();
  FLabelLine := TDictionary<string, Int>.Create();
  FLabelSec := TDictionary<string, string>.Create();
  FLabelOrder := TStringList.Create();
  FData := TStringList.Create();
  FCode := TStringList.Create();
  FImports := TStringList.Create();
  FImports.CaseSensitive := True;
  if AUnwind then
    FUnwind := TUnwBlock.CreateOwn('.Lmir_text_lo', '.Lmir_text_hi - .Lmir_text_lo');
end;

function TAsmModule.IsOwn: Boolean;
begin
  Result := FOwn;
end;

procedure TAsmModule.Declare(const AName, ABind: string; AFramed: Boolean);
var
  R: TAsmRoutine;
begin
  if FByName.ContainsKey(AName) then
    raise ESpliceError.Create('Routine ' + AName + ' declared twice');
  R := TAsmRoutine.Create();
  R.Name := AName;
  R.OwnBind := ABind;
  R.FirstLine := 0;
  R.LabelLine := 0;
  R.LastLine := -1;
  if AFramed and (FUnwind <> nil) then
  begin
    R.StartLbl := '.Lmir_s' + IntToStr(FRoutines.Count);
    R.EndLbl := '.Lmir_e' + IntToStr(FRoutines.Count);
  end;
  FRoutines.Add(R);
  FByName.Add(AName, R);
  if not FLabels.ContainsKey(AName) then
    FLabels.Add(AName, False);
end;

procedure TAsmModule.DeclareLabel(const AName: string; AThread: Boolean);
begin
  if not FLabels.ContainsKey(AName) then
    FLabels.Add(AName, AThread);
end;

procedure TAsmModule.AddData(const ASection: string; ALines: TStringList);
begin
  if ASection = 'text' then
  begin
    FCode.Add('.text');
    FCode.AddStrings(ALines);
    Exit;
  end;
  if ASection = 'data' then
    FData.Add('.data')
  else if ASection = 'rodata' then
    FData.Add('.section .rodata')
  else if ASection = 'tbss' then
    FData.Add('.section .tbss,"awT",@nobits')
  else if ASection = 'tdata' then
    FData.Add('.section .tdata,"awT",@progbits')
  else
    raise ESpliceError.Create('No section ' + ASection + ' for data');
  FData.AddStrings(ALines);
end;

procedure TAsmModule.AddImport(const ASymbol, ALib: string);
begin
  if FImports.IndexOf(ASymbol + #9 + ALib) < 0 then
    FImports.Add(ASymbol + #9 + ALib);
end;

function TAsmModule.Unfinished: string;
var
  I: Int;
begin
  Result := '';
  for I := 0 to FRoutines.Count - 1 do
    if not TAsmRoutine(FRoutines.Items[I]).Replaced then
      Result := Result + ' ' + TAsmRoutine(FRoutines.Items[I]).Name;
end;

{ A string as the operand of an .ascii directive of the imports section. }
function ImportOperand(const AText: string): string;
var
  I: Int;
begin
  Result := '';
  for I := 0 to Length(AText) - 1 do
  begin
    if (Copy(AText, I, 1) = '\') or (Copy(AText, I, 1) = '"') then
      Result := Result + '\';
    Result := Result + Copy(AText, I, 1);
  end;
end;

{ The whole text of a module of the program's own: the routines in the
  order they were declared, between the two labels the unwind table
  measures the code by; the data; the string pool; the unwind table; the
  names of the routines other libraries provide. }
function TAsmModule.OwnText: string;
var
  Fresh: TStringList;
  K, Tab: Int;
  R: TAsmRoutine;
  Pair: string;
begin
  Fresh := TStringList.Create();
  try
    Fresh.Add('.text');
    Fresh.Add('.Lmir_text_lo:');
    for K := 0 to FRoutines.Count - 1 do
    begin
      R := TAsmRoutine(FRoutines.Items[K]);
      if not R.Replaced then
        raise ESpliceError.Create('Routine ' + R.Name + ' has no body');
      Fresh.Add('.text');
      if R.OwnBind <> '' then
        Fresh.Add(R.OwnBind + ' ' + R.Name);
      Fresh.Add(R.Name + ':');
      if R.StartLbl <> '' then
        Fresh.Add(R.StartLbl + ':');
      Fresh.AddStrings(R.NewBody);
      if R.EndLbl <> '' then
        Fresh.Add(R.EndLbl + ':');
      if R.DbgEndLbl <> '' then
        Fresh.Add(R.DbgEndLbl + ':');
      Fresh.Add('.type ' + R.Name + ', @function');
    end;
    if FAdded <> nil then
      Fresh.AddStrings(FAdded);
    Fresh.AddStrings(FCode);
    Fresh.Add('.text');
    Fresh.Add('.Lmir_text_hi:');
    Fresh.Add('.section .note.GNU-stack,"",@progbits');
    Fresh.AddStrings(FData);
    WriteOwnStrings(Fresh);
    if FUnwind <> nil then
    begin
      Fresh.Add(#9'.section blaise_unwind,"aw",@progbits');
      Fresh.Add(#9'.balign 8');
      WriteUnwind(Fresh);
    end;
    Fresh.Add('.text');
    if FImports.Count > 0 then
    begin
      FImports.Sort();
      Fresh.Add('.section .blaise.imports,"",@progbits');
      for K := 0 to FImports.Count - 1 do
      begin
        Pair := FImports.Strings[K];
        Tab := Pos(#9, Pair);
        Fresh.Add(#9'.ascii "' + ImportOperand(Copy(Pair, 0, Tab)) + '"');
        Fresh.Add(#9'.byte 0');
        Fresh.Add(#9'.ascii "' + ImportOperand(Copy(Pair, Tab + 1, Length(Pair) - Tab - 1)) + '"');
        Fresh.Add(#9'.byte 0');
      end;
    end;
    Result := Fresh.Text;
  finally
    Fresh.Free();
  end;
end;

procedure TAsmModule.WriteOwnStrings(AOut: TStringList);
var
  K: Int;
begin
  if FOwnStrings = nil then
    Exit;
  AOut.Add('.section .rodata');
  for K := 0 to FOwnStrings.Count - 1 do
  begin
    AOut.Add('.balign 8');
    AOut.Add('__ms' + IntToStr(K) + ':');
    AOut.Add(#9'.quad ' + IntToStr(Length(FOwnStrings.Strings[K])));
    AOut.Add(#9'.long 0');
    AOut.Add(#9'.long -1');
    AOut.Add(#9'.quad ' + IntToStr(Length(FOwnStrings.Strings[K])));
    if Length(FOwnStrings.Strings[K]) > 0 then
      AOut.Add(#9'.ascii "' + AsmEscapeString(FOwnStrings.Strings[K]) + '"');
    AOut.Add(#9'.byte 0');
  end;
end;

constructor TAsmModule.Create(const AText: string);
begin
  FLines := TStringList.Create();
  FLines.Text := AText;
  FRoutines := TObjectList.Create(True);
  FByName := TDictionary<string, TAsmRoutine>.Create();
  FOldRecord := TDictionary<string, TUnwRoutine>.Create();
  FLabels := TDictionary<string, Boolean>.Create();
  FStrings := TDictionary<string, string>.Create();
  FLabelLine := TDictionary<string, Int>.Create();
  FLabelSec := TDictionary<string, string>.Create();
  FLabelOrder := TStringList.Create();
  Scan();
end;

destructor TAsmModule.Destroy;
begin
  FLabelOrder.Free();
  FLabelSec.Free();
  FLabelLine.Free();
  FOldRecord.Free();
  FUnwind.Free();
  FByName.Free();
  FRoutines.Free();
  FLines.Free();
  inherited Destroy();
end;

function AsmEscapeString(const AStr: string): string;
var
  I, C: Int;
begin
  Result := '';
  for I := 0 to Length(AStr) - 1 do
  begin
    C := Ord(AStr[I]);
    if C = 34 then
      Result := Result + '\"'
    else if C = 92 then
      Result := Result + '\\'
    else if (C < 32) or (C > 126) then
      Result := Result + '\' + Chr(48 + ((C shr 6) and 7)) + Chr(48 + ((C shr 3) and 7)) +
        Chr(48 + (C and 7))
    else
      Result := Result + Chr(C);
  end;
end;

function TAsmModule.HasLabel(const AName: string): Boolean;
begin
  Result := FLabels.ContainsKey(AName);
end;

function TAsmModule.IsThreadLabel(const AName: string): Boolean;
begin
  Result := False;
  if not FLabels.TryGetValue(AName, Result) then
    Result := False;
end;

function TAsmModule.RoutineNames(const AName, ALabel: string): Boolean;
var
  Rt: TAsmRoutine;
  I, P, E: Int;
  L, Ch: string;
  Before, After: Boolean;
begin
  Result := False;
  Rt := Self.Find(AName);
  if Rt = nil then
    Exit;
  for I := Rt.LabelLine to Rt.LastLine do
  begin
    L := FLines.Strings[I];
    P := Pos(ALabel, L);
    while P >= 0 do
    begin
      Before := True;
      if P > 0 then
      begin
        Ch := Copy(L, P - 1, 1);
        Before := not (((Ch >= 'A') and (Ch <= 'Z')) or ((Ch >= 'a') and (Ch <= 'z')) or
          ((Ch >= '0') and (Ch <= '9')) or (Ch = '_') or (Ch = '.') or (Ch = '$'));
      end;
      E := P + Length(ALabel);
      After := True;
      if E < Length(L) then
      begin
        Ch := Copy(L, E, 1);
        After := not (((Ch >= 'A') and (Ch <= 'Z')) or ((Ch >= 'a') and (Ch <= 'z')) or
          ((Ch >= '0') and (Ch <= '9')) or (Ch = '_') or (Ch = '.') or (Ch = '$'));
      end;
      if Before and After then
        Exit(True);
      P := PosEx(ALabel, L, P + 1);
    end;
  end;
end;

function TAsmModule.OnlySymbolIn(const AName, APrefix: string): string;
var
  Rt: TAsmRoutine;
  I, P, E: Int;
  L, Sym: string;
begin
  Result := '';
  Rt := Self.Find(AName);
  if Rt = nil then
    Exit;
  for I := Rt.LabelLine to Rt.LastLine do
  begin
    L := FLines.Strings[I];
    P := Pos('leaq ' + APrefix, L);
    if P < 0 then
      Continue;
    P := P + 5;
    E := P;
    while (E < Length(L)) and (Copy(L, E, 1) <> '(') do
      E := E + 1;
    Sym := Copy(L, P, E - P);
    if Result = '' then
      Result := Sym
    else if Result <> Sym then
      Exit('');
  end;
end;

function TAsmModule.ReleaseTargets(const AName: string): string;
var
  Rt: TAsmRoutine;
  I, P, E: Int;
  L: string;
begin
  Result := '';
  Rt := Self.Find(AName);
  if Rt = nil then
    Exit;
  for I := Rt.LabelLine to Rt.LastLine do
  begin
    L := FLines.Strings[I];
    E := Pos('(%rip), %rdi', L);
    if E < 0 then
      E := Pos('(%rip), %rbx', L);
    if E < 0 then
      Continue;
    P := Pos('q ', L);
    if (P < 0) or (P > E) then
      Continue;
    Result := Result + ' ' + Copy(L, P + 2, E - P - 2);
  end;
end;

{ The number that opens AText, up to the bracket; -1 when it is not one. }
function LeadingOffset(const AText: string): Int;
var
  I: Int;
begin
  Result := 0;
  I := 0;
  while (I < Length(AText)) and (Copy(AText, I, 1) <> '(') do
  begin
    if (Copy(AText, I, 1) < '0') or (Copy(AText, I, 1) > '9') then
      Exit(-1);
    Result := Result * 10 + (Ord(AText[I]) - Ord('0'));
    I := I + 1;
  end;
  if I >= Length(AText) then
    Result := -1;
end;

function TAsmModule.ElemHookShape(const ASym: string): string;
var
  I, Base, Ofs, Pending: Int;
  L, Kind, Size: string;
  InRelease: Boolean;
begin
  Result := '';
  I := FLines.IndexOf(ASym + ':');
  if I < 0 then
    Exit;
  InRelease := False;
  Base := 0;
  Pending := -1;
  Size := '';
  I := I + 1;
  while I < FLines.Count do
  begin
    L := FLines.Strings[I];
    I := I + 1;
    if L = #9'ret' then
      Break;
    if Copy(L, 0, 5) = '.Ldhr' then
    begin
      { the half that releases: the other one retains the same places }
      InRelease := True;
      Continue;
    end;
    if not InRelease then
      Continue;
    if Copy(L, 0, 5) = '.Ldhn' then
    begin
      { then the step to the next element }
      if (I < FLines.Count) and (Copy(FLines.Strings[I], 0, 7) = #9'addq $') and
         (Pos(', %rbx', FLines.Strings[I]) > 0) then
        Size := Copy(FLines.Strings[I], 7, Pos(',', FLines.Strings[I]) - 7);
      Break;
    end;
    if (L = #9'pushq %r14') or (L = #9'subq $8, %rsp') or (L = #9'addq $8, %rsp') then
      Continue;
    if L = #9'popq %r14' then
    begin
      Base := 0;
      Continue;
    end;
    if (Copy(L, 0, 6) = #9'leaq ') and (Pos('(%rbx), %r14', L) > 0) and (Base = 0) then
    begin
      Base := LeadingOffset(Copy(L, 6, Length(L) - 6));
      if Base <= 0 then
        Exit('');
      Continue;
    end;
    if (Copy(L, 0, 6) = #9'movq ') and (Pending < 0) and
       ((Pos('(%rbx), %rdi', L) > 0) or (Pos('(%r14), %rdi', L) > 0)) then
    begin
      Ofs := LeadingOffset(Copy(L, 6, Length(L) - 6));
      if Ofs < 0 then
        Exit('');
      if Pos('(%r14)', L) > 0 then
      begin
        if Base = 0 then
          Exit('');
        Ofs := Ofs + Base;
      end
      else if Base <> 0 then
        Exit('');
      Pending := Ofs;
      Continue;
    end;
    if (Copy(L, 0, 7) = #9'callq ') and (Pending >= 0) then
    begin
      if L = #9'callq _StringRelease' then
        Kind := 'string'
      else if L = #9'callq _ClassRelease' then
        Kind := 'class'
      else if L = #9'callq _DynArrayRelease' then
        Kind := 'dynarray'
      else
        Exit('');
      Result := Result + ' ' + Kind + ' ' + IntToStr(Pending);
      Pending := -1;
      Continue;
    end;
    { anything else is a walk this does not read }
    Exit('');
  end;
  if (Size = '') or (Pending >= 0) or (Result = '') then
    Exit('');
  Result := Size + Result;
end;

function TAsmModule.ElemHookWithShape(const AName, AShape: string): string;
var
  Rt: TAsmRoutine;
  I, P, E: Int;
  L, Sym: string;
begin
  Result := '';
  Rt := Self.Find(AName);
  if (Rt = nil) or (AShape = '') then
    Exit;
  for I := Rt.LabelLine to Rt.LastLine do
  begin
    L := FLines.Strings[I];
    P := Pos('leaq __DynElems_', L);
    if P < 0 then
      Continue;
    P := P + 5;
    E := P;
    while (E < Length(L)) and (Copy(L, E, 1) <> '(') do
      E := E + 1;
    Sym := Copy(L, P, E - P);
    if Self.ElemHookShape(Sym) = AShape then
      Exit(Sym);
  end;
end;

function TAsmModule.OwnString(const AValue: string): string;
var
  I: Int;
begin
  if FOwnStrings = nil then
  begin
    FOwnStrings := TStringList.Create();
    FOwnIndex := TDictionary<string, Int>.Create();
  end;
  if not FOwnIndex.TryGetValue(AValue, I) then
  begin
    I := FOwnStrings.Count;
    FOwnStrings.Add(AValue);
    FOwnIndex.Add(AValue, I);
  end;
  Result := '__ms' + IntToStr(I);
end;

function TAsmModule.StringLabel(const AValue: string): string;
begin
  Result := '';
  if not FStrings.TryGetValue(AsmEscapeString(AValue), Result) then
    Result := '';
end;

procedure TAsmModule.Scan;
var
  I, J, Prev, Listed: Int;
  Name, L, Sec, Cur: string;
  Tls: Boolean;
  R: TAsmRoutine;
  Rec: TUnwRoutine;
begin
  FRoutines.Clear();
  FByName.Clear();
  FOldRecord.Clear();
  FLabels.Clear();
  FStrings.Clear();
  Tls := False;
  FLabelLine.Clear();
  FLabelSec.Clear();
  FLabelOrder.Clear();
  Cur := 'text';
  for I := 0 to FLines.Count - 1 do
  begin
    L := FLines.Strings[I];
    { which section the labels that follow are in: a thread's or not }
    Sec := L;
    if Copy(Sec, 0, 1) = #9 then
      Sec := Copy(Sec, 1, Length(Sec) - 1);
    if Copy(Sec, 0, 9) = '.section ' then
    begin
      Tls := (Pos('.tbss', Sec) >= 0) or (Pos('.tdata', Sec) >= 0);
      if Pos('.tbss', Sec) >= 0 then
        Cur := 'tbss'
      else if Pos('.tdata', Sec) >= 0 then
        Cur := 'tdata'
      else if Pos('.rodata', Sec) >= 0 then
        Cur := 'rodata'
      else
        Cur := Sec;
    end
    else if (Sec = '.text') or (Sec = '.data') or (Sec = '.bss') then
    begin
      Tls := False;
      Cur := Copy(Sec, 1, Length(Sec) - 1);
    end;
    if (Length(L) < 2) or (Copy(L, Length(L) - 1, 1) <> ':') or
       (Copy(L, 0, 1) = '.') or (Copy(L, 0, 1) = #9) or (Pos(' ', L) >= 0) then
      Continue;
    Name := Copy(L, 0, Length(L) - 1);
    if not FLabels.ContainsKey(Name) then
    begin
      FLabels.Add(Name, Tls);
      FLabelLine.Add(Name, I);
      FLabelSec.Add(Name, Cur);
      FLabelOrder.Add(Name);
    end;
    { a string literal of upstream's pool: a 24-byte header, the bytes, a NUL }
    if (Copy(Name, 0, 3) = '__s') and (I + 5 < FLines.Count) and
       (FLines.Strings[I + 3] = #9'.long -1') then
    begin
      L := FLines.Strings[I + 5];
      if L = #9'.byte 0' then
        L := ''
      else if (Copy(L, 0, 9) = #9'.ascii "') and (Copy(L, Length(L) - 1, 1) = '"') then
        L := Copy(L, 9, Length(L) - 10)
      else
        Continue;
      if not FStrings.ContainsKey(L) then
        FStrings.Add(L, Name);
    end;
  end;
  for I := 0 to FLines.Count - 1 do
  begin
    L := FLines.Strings[I];
    if (Copy(L, 0, 9) = #9'.section') and (Pos('blaise_unwind', L) >= 0) then
    begin
      FUnwind := TUnwBlock.Create(FLines, I);
      for J := 0 to FUnwind.Routines.Count - 1 do
      begin
        Rec := TUnwRoutine(FUnwind.Routines.Items[J]);
        FOldRecord.Add(Rec.StartLbl, Rec);
      end;
      Break;
    end;
  end;
  { A routine ends at its '.type Name, @function' line; its entry label is
    the nearest 'Name:' line above, after the previous routine's end. }
  Prev := -1;
  Listed := 0;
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
    L := FLines.Strings[R.LabelLine + 1];
    if IsLabelLine(L, '.Lunw_s') then
      R.StartLbl := Copy(L, 0, Length(L) - 1);
    L := FLines.Strings[I - 1];
    if IsLabelLine(L, '.Ldbg_end_') then
    begin
      { a debug build marks the routine's end once more, for the debug
        information; the label has to outlive a replaced body }
      R.DbgEndLbl := Copy(L, 0, Length(L) - 1);
      L := FLines.Strings[I - 2];
    end;
    if IsLabelLine(L, '.Lunw_e') then
      R.EndLbl := Copy(L, 0, Length(L) - 1);
    R.InUnwindTable := (R.StartLbl <> '') and FOldRecord.ContainsKey(R.StartLbl);
    if R.InUnwindTable then
      Inc(Listed);
    FRoutines.Add(R);
    if not FByName.ContainsKey(Name) then
      FByName.Add(Name, R);
    Prev := I;
  end;
  if (FUnwind <> nil) and (Listed <> FUnwind.Routines.Count) then
    raise ESpliceError.Create('The unwind table lists ' + IntToStr(FUnwind.Routines.Count) +
      ' routines but only ' + IntToStr(Listed) + ' of them were found in the text');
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
      ' has managed frame slots in the unwind table; its body cannot be replaced' +
      ' without a new record for the table');
  ReplaceRoutine(AName, ABody, nil);
end;

procedure TAsmModule.ReplaceRoutine(const AName: string; ABody: TStringList;
  AUnwind: TUnwRoutine);
var
  R: TAsmRoutine;
begin
  R := Find(AName);
  if R = nil then
    raise ESpliceError.Create('No routine named ' + AName);
  if (AUnwind <> nil) and AUnwind.IsEmpty() then
  begin
    AUnwind.Free();
    AUnwind := nil;
  end;
  if (AUnwind <> nil) and ((R.StartLbl = '') or (R.EndLbl = '') or (FUnwind = nil)) then
    raise ESpliceError.Create('Routine ' + AName +
      ' has no place in the unwind table, and its new body owns managed values');
  if AUnwind <> nil then
  begin
    AUnwind.StartLbl := R.StartLbl;
    AUnwind.EndLbl := R.EndLbl;
  end;
  if R.NewBody = nil then
    R.NewBody := TStringList.Create();
  R.NewBody.Clear();
  R.NewBody.AddStrings(ABody);
  R.NewUnwind.Free();
  R.NewUnwind := AUnwind;
  if not R.Replaced then
    Inc(FReplaced);
  R.Replaced := True;
end;

procedure TAsmModule.AddRoutine(const AName: string; ABody: TStringList);
begin
  if FAdded = nil then
    FAdded := TStringList.Create();
  FAdded.Add('.text');
  FAdded.Add(AName + ':');
  FAdded.AddStrings(ABody);
  FAdded.Add('.type ' + AName + ', @function');
  if not FLabels.ContainsKey(AName) then
    FLabels.Add(AName, False);
end;

{ The table again, each routine with the record of the body it now has.  The
  routines are in the order of the text, which is the order of their start
  addresses the runtime's search relies on. }
procedure TAsmModule.WriteUnwind(AOut: TStringList);
var
  Records: TObjectList;
  K: Int;
  R: TAsmRoutine;
  Rec: TUnwRoutine;
begin
  Records := TObjectList.Create(False);
  try
    for K := 0 to FRoutines.Count - 1 do
    begin
      R := TAsmRoutine(FRoutines.Items[K]);
      if R.Replaced then
      begin
        if R.NewUnwind <> nil then
          Records.Add(R.NewUnwind);
      end
      else if (R.StartLbl <> '') and FOldRecord.TryGetValue(R.StartLbl, Rec) then
        Records.Add(Rec);
    end;
    FUnwind.Write(Records, AOut);
  finally
    Records.Free();
  end;
end;

function TAsmModule.DataBlock(const AName: string): string;
var
  I, First, Last, N: Int;
  L: string;
  SB: TStringBuilder;
begin
  Result := '';
  if not FLabelLine.TryGetValue(AName, I) then
    Exit;
  First := I;
  while First > 0 do
  begin
    L := FLines.Strings[First - 1];
    if (Copy(L, 0, 8) = '.balign ') or (Copy(L, 0, 7) = '.globl ') or (Copy(L, 0, 6) = '.weak ') then
      Dec(First)
    else
      Break;
  end;
  Last := I;
  while Last + 1 < FLines.Count do
  begin
    L := FLines.Strings[Last + 1];
    if (Copy(L, 0, 1) = #9) and (Copy(L, 0, 9) <> #9'.section') then
      Inc(Last)
    else
      Break;
  end;
  FLabelSec.TryGetValue(AName, Result);
  { a block can be a whole embedded file, a line a byte: joined in one
    buffer, not by a concatenation per line }
  SB := TStringBuilder.Create();
  try
    SB.Append(Result);
    for N := First to Last do
    begin
      SB.AppendByte(10);
      SB.Append(FLines.Strings[N]);
    end;
    Result := SB.ToString();
  finally
    SB.Free();
  end;
end;

function TAsmModule.HeadOf(const AName: string): string;
var
  R: TAsmRoutine;
  I: Int;
  L: string;
begin
  Result := '';
  R := Find(AName);
  if R = nil then
    Exit;
  for I := R.FirstLine to R.LabelLine - 1 do
  begin
    L := FLines.Strings[I];
    if L = '.globl ' + AName then
      Result := '.globl'
    else if L = '.weak ' + AName then
      Result := '.weak';
  end;
end;

function TAsmModule.BodyText(const AName: string): string;
var
  R: TAsmRoutine;
  I: Int;
begin
  Result := '';
  R := Find(AName);
  if R = nil then
    Exit;
  for I := R.LabelLine + 1 to R.LastLine - 1 do
    Result := Result + FLines.Strings[I] + #10;
end;

function TAsmModule.OtherLabels: TStringList;
var
  I: Int;
begin
  Result := TStringList.Create();
  for I := 0 to FLabelOrder.Count - 1 do
    if not FByName.ContainsKey(FLabelOrder.Strings[I]) then
      Result.Add(FLabelOrder.Strings[I]);
end;

function TAsmModule.Text: string;
var
  Fresh: TStringList;
  I, K: Int;
  R: TAsmRoutine;
  TableDone: Boolean;

  procedure CopyUpTo(ALine: Int);
  var
    N: Int;
  begin
    for N := I to ALine do
      Fresh.Add(FLines.Strings[N]);
    I := ALine + 1;
  end;

  procedure Table;
  begin
    CopyUpTo(FUnwind.FirstLine - 1);
    WriteUnwind(Fresh);
    I := FUnwind.LastLine + 1;
    TableDone := True;
  end;

begin
  if FOwn then
    Exit(OwnText());
  if (FReplaced = 0) and (FAdded = nil) and (FOwnStrings = nil) then
    Exit(FLines.Text);
  Fresh := TStringList.Create();
  try
    I := 0;
    TableDone := FUnwind = nil;
    for K := 0 to FRoutines.Count - 1 do
    begin
      R := TAsmRoutine(FRoutines.Items[K]);
      if not R.Replaced then
        Continue;
      if (not TableDone) and (FUnwind.FirstLine < R.FirstLine) then
        Table();
      CopyUpTo(R.LabelLine);
      if R.StartLbl <> '' then
        Fresh.Add(R.StartLbl + ':');
      Fresh.AddStrings(R.NewBody);
      if R.EndLbl <> '' then
        Fresh.Add(R.EndLbl + ':');
      if R.DbgEndLbl <> '' then
        Fresh.Add(R.DbgEndLbl + ':');
      I := R.LastLine;
    end;
    if not TableDone then
      Table();
    CopyUpTo(FLines.Count - 1);
    if FAdded <> nil then
      Fresh.AddStrings(FAdded);
    WriteOwnStrings(Fresh);
    Result := Fresh.Text;
  finally
    Fresh.Free();
  end;
end;

end.
