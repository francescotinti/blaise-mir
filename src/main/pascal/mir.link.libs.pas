(* Which libraries the loader is to bring for a program that binds them.

  A program names a library the short way ('m', 'ssl'); the loader wants the
  name the library itself goes by (libm.so.6).  That name is read from the
  library's file, found the way a linker finds it; a file that is a linker
  script names the files or libraries to look at instead.  A library that is
  not on this machine keeps the name it is expected to have. *)
unit mir.link.libs;

interface

uses
  Classes, SysUtils, mir.link.elf;

{ where a library is looked for: the directories asked for, then the
  environment's, then the system's }
procedure MirLibraryDirs(AExtra, AOut: TStringList);
{ the names the loader is to bring for the library AName, added to ANeeded }
procedure MirLibraryNames(const AName: string; ADirs, ANeeded, AVisited: TStringList);

implementation

function U16(const B: string; At: Int64): Int64;
begin
  Result := (B[Int(At)] and $FF) or ((B[Int(At) + 1] and $FF) shl 8);
end;

function U32(const B: string; At: Int64): Int64;
begin
  Result := U16(B, At) or (U16(B, At + 2) shl 16);
end;

function U64(const B: string; At: Int64): Int64;
begin
  Result := U32(B, At) or (U32(B, At + 4) shl 32);
end;

function Find(const ASub, S: string): Int;
var
  I, J, N, M: Int;
begin
  N := Length(S);
  M := Length(ASub);
  I := 0;
  while I + M <= N do
  begin
    J := 0;
    while (J < M) and (S[I + J] = ASub[J]) do
      J := J + 1;
    if J = M then
    begin
      Result := I;
      Exit;
    end;
    I := I + 1;
  end;
  Result := -1;
end;

function ExpectedName(const AName: string): string;
begin
  if SameText(AName, 'pthread') then
    Result := 'libpthread.so.0'
  else if SameText(AName, 'm') then
    Result := 'libm.so.6'
  else if SameText(AName, 'dl') then
    Result := 'libdl.so.2'
  else if SameText(AName, 'rt') then
    Result := 'librt.so.1'
  else if SameText(AName, 'c') then
    Result := 'libc.so.6'
  else
    Result := 'lib' + AName + '.so';
end;

procedure AddDir(AOut: TStringList; const ADir: string);
begin
  if (ADir <> '') and (AOut.IndexOf(ADir) < 0) then
    AOut.Add(ADir);
end;

procedure AddColonList(AOut: TStringList; const AList: string);
var
  Seg: string;
  I: Int;
begin
  Seg := '';
  for I := 0 to Length(AList) - 1 do
    if AList[I] = 58 then
    begin
      AddDir(AOut, Seg);
      Seg := '';
    end
    else
      Seg := Seg + Chr(AList[I]);
  AddDir(AOut, Seg);
end;

procedure MirLibraryDirs(AExtra, AOut: TStringList);
var
  I: Int;
begin
  if AExtra <> nil then
    for I := 0 to AExtra.Count - 1 do
      AddDir(AOut, AExtra.Strings[I]);
  AddColonList(AOut, GetEnvironmentVariable('LD_LIBRARY_PATH'));
  AddColonList(AOut, GetEnvironmentVariable('LIBRARY_PATH'));
  AddDir(AOut, '/lib/x86_64-linux-gnu');
  AddDir(AOut, '/usr/lib/x86_64-linux-gnu');
  AddDir(AOut, '/usr/local/lib');
  AddDir(AOut, '/lib');
  AddDir(AOut, '/usr/lib');
end;

{ The name a shared library goes by, from its own dynamic table; empty when
  the bytes are not such a library or it gives itself no name. }
function OwnName(const B: string): string;
var
  PhNum, PhSize, I: Int;
  PhOff, Ent, DynOff, DynSize, Names, NameAt, D, Tag, Val, Lo, Size, At: Int64;
begin
  Result := '';
  if Length(B) < 64 then
    Exit;
  if (U32(B, 0) <> $464C457F) or ((B[4] and $FF) <> 2) or (U16(B, 16) <> 3) then
    Exit;
  PhOff := U64(B, 32);
  PhSize := Int(U16(B, 54));
  PhNum := Int(U16(B, 56));
  if (PhOff <= 0) or (PhNum <= 0) or (PhSize < 56) then
    Exit;
  DynOff := 0;
  DynSize := 0;
  for I := 0 to PhNum - 1 do
  begin
    Ent := PhOff + Int64(I) * PhSize;
    if Ent + 56 > Length(B) then
      Exit;
    if U32(B, Ent) = 2 then
    begin
      DynOff := U64(B, Ent + 8);
      DynSize := U64(B, Ent + 32);
      Break;
    end;
  end;
  if (DynOff <= 0) or (DynSize <= 0) then
    Exit;
  Names := -1;
  NameAt := -1;
  D := DynOff;
  while D + 16 <= DynOff + DynSize do
  begin
    if D + 16 > Length(B) then
      Break;
    Tag := U64(B, D);
    Val := U64(B, D + 8);
    if Tag = 0 then
      Break;
    if Tag = 5 then
      Names := Val
    else if Tag = 14 then
      NameAt := Val;
    D := D + 16;
  end;
  if (Names < 0) or (NameAt < 0) then
    Exit;
  { the table of names is given by address: find the part of the file loaded there }
  At := -1;
  for I := 0 to PhNum - 1 do
  begin
    Ent := PhOff + Int64(I) * PhSize;
    if U32(B, Ent) <> 1 then
      Continue;
    Lo := U64(B, Ent + 16);
    Size := U64(B, Ent + 32);
    if (Names >= Lo) and (Names < Lo + Size) then
    begin
      At := U64(B, Ent + 8) + (Names - Lo);
      Break;
    end;
  end;
  if (At < 0) or (At + NameAt >= Length(B)) then
    Exit;
  At := At + NameAt;
  while (At < Length(B)) and (B[Int(At)] <> 0) do
  begin
    Result := Result + Chr(B[Int(At)]);
    At := At + 1;
  end;
end;

{ The words between the brackets of a linker script's INPUT(...) and
  GROUP(...); False when the text is not such a script. }
function ScriptWords(const AText: string; AWords: TStringList): Boolean;
var
  I, C: Int;
  Word: string;
  Inside: Boolean;
begin
  Result := False;
  AWords.Clear();
  if (Length(AText) >= 4) and (U32(AText, 0) = $464C457F) then
    Exit;
  if (Find('INPUT', AText) < 0) and (Find('GROUP', AText) < 0) then
    Exit;
  Inside := False;
  Word := '';
  for I := 0 to Length(AText) - 1 do
  begin
    C := AText[I] and $FF;
    if C = 40 then
    begin
      Inside := True;
      Word := '';
    end
    else if C = 41 then
    begin
      if Word <> '' then
        AWords.Add(Word);
      Word := '';
      Inside := False;
    end
    else if Inside then
    begin
      if (C = 32) or (C = 9) or (C = 10) or (C = 13) or (C = 44) then
      begin
        if Word <> '' then
          AWords.Add(Word);
        Word := '';
      end
      else
        Word := Word + Chr(C);
    end;
  end;
  Result := AWords.Count > 0;
end;

function LibraryFile(const AName: string; ADirs: TStringList): string;
var
  I: Int;
  Cand: string;
begin
  Result := '';
  for I := 0 to ADirs.Count - 1 do
  begin
    Cand := ADirs.Strings[I] + '/lib' + AName + '.so';
    if FileExists(Cand) then
    begin
      Result := Cand;
      Exit;
    end;
  end;
  { no development link, but the library itself may be there }
  for I := 0 to ADirs.Count - 1 do
  begin
    Cand := ADirs.Strings[I] + '/' + ExpectedName(AName);
    if FileExists(Cand) then
    begin
      Result := Cand;
      Exit;
    end;
  end;
end;

procedure Need(ANeeded: TStringList; const AName: string);
begin
  if ANeeded.IndexOf(AName) < 0 then
    ANeeded.Add(AName);
end;

procedure MirLibraryNames(const AName: string; ADirs, ANeeded, AVisited: TStringList);
var
  Path, Bytes, Name, Word: string;
  Words: TStringList;
  I, At: Int;
begin
  if AVisited.IndexOf(AName) >= 0 then
    Exit;
  AVisited.Add(AName);
  Path := LibraryFile(AName, ADirs);
  if Path = '' then
  begin
    Need(ANeeded, ExpectedName(AName));
    Exit;
  end;
  Bytes := MirReadBytes(Path);
  Name := OwnName(Bytes);
  if Name <> '' then
  begin
    Need(ANeeded, Name);
    Exit;
  end;
  Words := TStringList.Create();
  try
    if not ScriptWords(Bytes, Words) then
    begin
      Need(ANeeded, ExpectedName(AName));
      Exit;
    end;
    for I := 0 to Words.Count - 1 do
    begin
      Word := Words.Strings[I];
      if (Length(Word) >= 2) and (Word[0] = 45) and (Word[1] = 108) then
        MirLibraryNames(Copy(Word, 2, Length(Word) - 2), ADirs, ANeeded, AVisited)
      else
      begin
        { a file, perhaps with its directory, or a word of the script's own }
        Word := ExtractFileName(Word);
        At := Find('.so', Word);
        if (Find('lib', Word) = 0) and (At >= 0) then
        begin
          if Find('.so.', Word) >= 0 then
            Need(ANeeded, Word)
          else
            MirLibraryNames(Copy(Word, 3, At - 3), ADirs, ANeeded, AVisited);
        end;
      end;
    end;
  finally
    Words.Free();
  end;
end;

end.
