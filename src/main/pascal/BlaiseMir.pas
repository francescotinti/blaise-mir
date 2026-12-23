{
  blaise-mir - an IR-based code generator, assembler and linker for the
  Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.

  Parts of this file are taken from the Blaise compiler's own driver,
  compiler/src/main/pascal/Blaise.pas, Copyright (c) 2026 Graeme Geldenhuys,
  licensed under the Apache License v2.0 with Runtime Library Exception
  (upstream/LICENSE, upstream/NOTICE).  That file is a program, so what it
  declares cannot be used from here, and it is repeated instead, changed as
  the comment at each place says: IndexOfUnit, UsesReady,
  AnalyseUnitsInPhases and IsRTLOwnedUnit.
}
program BlaiseMir;

{ The driver.  Runs upstream's unit loader and semantic analysis through
  their public units, and then one of three things:

    no flag     upstream's backend, assembler and linker: the reference
    --mir       upstream's module, with the body of every routine the IR
                covers spliced over upstream's (mir.splice)
    --mir-own   nothing of upstream's backend: the module is lowered, emitted,
                assembled (mir.encode.x86_64, mir.obj) and linked
                (mir.link.elf) here, on a runtime compiled here

  It follows the whole-program path of upstream's Blaise.pas (the one
  --no-incremental takes): every unit is analysed and generated into one
  module.  Not handled: prebuilt unit objects on the search path and
  targets other than
  Linux x86-64.  See docs/USAGE.md for the options. }

uses
  SysUtils, Classes, contnrs,
  uLexer, uParser, uAST, uSymbolTable, uSemantic,
  blaise.codegen, blaise.codegen.target, blaise.codegen.driver,
  blaise.codegen.native.driver,
  uUnitLoader, uUnitInterface, uUnitInterfaceIO, uSemanticExport,
  uConfig, uToolchain, uDebugOPDF, uDebugFacts, uUnwindFacts,
  mir.splice, mir.unwind, mir.data, mir.instr, mir.print, mir.verify, mir.lower.base, mir.lower, mir.synth, mir.homes, mir.live, mir.arc, mir.opt, mir.emit.x86_64,
  mir.obj, mir.encode.x86_64, mir.link.elf, mir.link.libs,
  blaise.assembler.x86_64, blaise.elfreader, blaise.linker.elf;

procedure Fail(const AMsg: string);
begin
  WriteLn(StdErr, 'blaise-mir: ', AMsg);
  Halt(1);
end;

{ The runtime's objects, each unit compiled here (--mir-unit) and kept:
  beside the compiler, under the target, the compiler's identity and the
  sources' content, as upstream keeps its own.  An object older than the
  compiler or than the sources is made again.  Each is built in a directory
  of this process and moved into place whole, so that compilers running
  side by side never read a half-written one.  '' when all are there, else
  what went wrong. }
function OwnRuntime(AOpts: TBackendOpts; AStatic: Boolean; AObjects: TStringList): string;
var
  Units, Args: TStringList;
  SrcDir, Root, Dir, Build, Src, Obj, Tmp, Msg: string;
  Newest, Mine: Int64;
  I, Code: Int;
begin
  Result := '';
  if AOpts.RTLSrcDir <> '' then
    SrcDir := ExpandFileName(AOpts.RTLSrcDir)
  else
  begin
    SrcDir := GetEnvironmentVariable('BLAISE_RTL_SRC');
    if SrcDir = '' then
      SrcDir := ExpandFileName(RTLSourceDir());
  end;
  if not DirectoryExists(SrcDir) then
    Exit('the runtime''s sources are not at ' + SrcDir + '; pass --rtl-src');
  Root := AOpts.RTLCacheDir;
  if Root = '' then
    Root := GetEnvironmentVariable('BLAISE_RTL_CACHE');
  if Root = '' then
    Root := ExtractFilePath(ExecutablePath()) + 'rtl';
  { apart from upstream's objects, which the other modes link }
  Root := IncludeTrailingPathDelimiter(ExpandFileName(Root)) + 'mir';
  { and the optimised ones apart from the others }
  if MirOpt then
    Root := Root + '-opt';
  Units := BuildRTLUnitList(AStatic, AOpts.Target.OS, AOpts.Target.CPU);
  try
    Dir := IncludeTrailingPathDelimiter(RTLObjectCacheDir(AOpts.Target,
      RTLSourceKey(SrcDir, Units), Root));
    ForceDirectories(Dir);
    if not DirectoryExists(Dir) then
      Exit('cannot create the directory for the runtime''s objects, ' + Dir);
    Build := Dir + 'build-' + IntToStr(GetProcessID());
    Newest := NewestRTLSourceAge(SrcDir, Units);
    Mine := FileAge(ExecutablePath());
    if Mine > Newest then
      Newest := Mine;
    for I := 0 to Units.Count - 1 do
    begin
      Src := IncludeTrailingPathDelimiter(SrcDir) + Units.Strings[I] + '.pas';
      Obj := Dir + Units.Strings[I] + '.o';
      if not FileExists(Src) then
        Exit('a unit of the runtime has no source: ' + Src);
      if (not FileExists(Obj)) or (FileAge(Obj) < Newest) then
      begin
        ForceDirectories(Build);
        Tmp := IncludeTrailingPathDelimiter(Build) + Units.Strings[I] + '.o';
        Args := TStringList.Create();
        try
          Args.Add('--mir-unit');
          if MirOpt then
            Args.Add('--mir-opt');
          Args.Add('--source');
          Args.Add(Src);
          Args.Add('--unit-path');
          Args.Add(SrcDir);
          Args.Add('--output');
          Args.Add(Tmp);
          Code := RunProcess(ExecutablePath(), Args, Msg);
        finally
          Args.Free();
        end;
        if Code <> 0 then
          Exit('the runtime''s unit ' + Units.Strings[I] + ' could not be compiled: ' + Msg);
        if not RenameFile(Tmp, Obj) then
          Exit('the runtime''s object ' + Obj + ' could not be put in place');
      end;
      AObjects.Add(Obj);
    end;
    if DirectoryExists(Build) then
      RemoveDir(Build);
  finally
    Units.Free();
  end;
end;

function IsOurSymbol(const AName: string): Boolean;
begin
  Result := (Copy(AName, 0, 9) = 'typeinfo_') or (Copy(AName, 0, 7) = 'vtable_') or
    (Copy(AName, 0, 5) = 'itab_') or (Copy(AName, 0, 9) = 'impllist_') or
    (Copy(AName, 0, 5) = '__cn_') or (Copy(AName, 0, 5) = '__mn_');
end;

function Joined(AList: TStringList): string;
var
  I: Int;
begin
  Result := '';
  for I := 0 to AList.Count - 1 do
  begin
    if Result <> '' then
      Result := Result + ', ';
    Result := Result + AList.Strings[I];
  end;
end;

{ The program linked here, from the module's own object and the runtime's
  own objects.  It stands on its own when it can; when it binds a C library,
  or needs a symbol the runtime does not define, or is asked to, it is left
  for the loader to finish against the C library, as upstream leaves it,
  with upstream's note saying why.  False when the link is not ours to do --
  another target, the leak report, or a mistake upstream reports -- and the
  caller links the old way.
  With ACheck the same objects go through upstream's linker too, and the
  two images must be the same bytes. }
function LinkHere(const AText, AOutput: string; AOpts: TBackendOpts;
  ACheck: Boolean): Boolean;
var
  Obj: TMirObject;
  Module, Mine, Theirs, Err: string;
  Paths, Missing, Dirs, Needed, Visited: TStringList;
  L: TMirLinker;
  U: TLinker;
  I, N, Attempt: Int;
  Dynamic, UserLibs, Done, Tracked: Boolean;
begin
  Result := False;
  UserLibs := (AOpts.UserLinkLibs <> nil) and (AOpts.UserLinkLibs.Count > 0);
  if (AOpts.Target.OS <> osLinux) or (AOpts.Target.CPU <> cpuX86_64) or
     ((AOpts.LinkMode = lmStatic) and UserLibs) then
    Exit;
  { leak tracking prints its report through the C library's exit hooks:
    it asks for the loader as a C library does, unless told otherwise }
  Tracked := AOpts.DebugMode and (AOpts.LinkMode <> lmStatic) and (AOpts.LinkMode <> lmDynamic);
  Dynamic := (AOpts.LinkMode = lmDynamic) or UserLibs or Tracked;
  if Tracked then
    WriteLn(StdErr, 'note: linking dynamically against libc: --debug needs ',
      '__cxa_atexit to run the leak report at exit');
  Obj := nil;
  try
    Obj := MirAssemble(AText);
    Module := Obj.ElfBytes();
  except
    on E: Exception do
      Fail('assembler: ' + E.Message);
  end;
  Obj.Free();
  Paths := TStringList.Create();
  Missing := TStringList.Create();
  Needed := TStringList.Create();
  try
    if Dynamic and (AOpts.LinkLibs <> nil) then
    begin
      Dirs := TStringList.Create();
      Visited := TStringList.Create();
      try
        MirLibraryDirs(AOpts.LibPaths, Dirs);
        for I := 0 to AOpts.LinkLibs.Count - 1 do
          MirLibraryNames(AOpts.LinkLibs.Strings[I], Dirs, Needed, Visited);
      finally
        Visited.Free();
        Dirs.Free();
      end;
    end;
    Attempt := 0;
    Done := False;
    Mine := '';
    while (not Done) and (Attempt < 2) do
    begin
      Attempt := Attempt + 1;
      Paths.Clear();
      Missing.Clear();
      Err := OwnRuntime(AOpts, not Dynamic, Paths);
      if Err <> '' then
        Fail(Err);
      L := TMirLinker.Create();
      try
        try
          L.SetDynamic(Dynamic);
          if Dynamic then
            for I := 0 to Needed.Count - 1 do
              L.NeedLibrary(Needed.Strings[I]);
          L.Add(TInObject.Create(AOutput + '.o', Module));
          for I := 0 to Paths.Count - 1 do
            L.AddFile(Paths.Strings[I]);
          if L.Unresolved(Missing) > 0 then
          begin
            { a symbol of the compiler's own that nothing defines is a mistake
              no library can mend, and a program asked to stand on its own
              cannot go to the loader: upstream says so }
            for I := 0 to Missing.Count - 1 do
              if IsOurSymbol(Missing.Strings[I]) then
                Exit;
            if not Dynamic then
            begin
              if AOpts.LinkMode = lmStatic then
                Exit;
              Dynamic := True;
              if AOpts.LinkLibs <> nil then
              begin
                Dirs := TStringList.Create();
                Visited := TStringList.Create();
                try
                  MirLibraryDirs(AOpts.LibPaths, Dirs);
                  for I := 0 to AOpts.LinkLibs.Count - 1 do
                    MirLibraryNames(AOpts.LinkLibs.Strings[I], Dirs, Needed, Visited);
                finally
                  Visited.Free();
                  Dirs.Free();
                end;
              end;
              WriteLn(StdErr, 'note: linking dynamically against libc: ',
                'unresolved C symbols (', Joined(Missing), ')');
              Continue;
            end;
          end;
          Mine := L.Link('_start');
          Done := True;
        except
          on E: Exception do
            Fail('linker: ' + E.Message);
        end;
      finally
        L.Free();
      end;
    end;
    if UserLibs and (AOpts.LinkMode <> lmDynamic) and (not Tracked) then
      WriteLn(StdErr, 'note: linking dynamically against libc: the program ',
        'binds external C libraries (', Joined(AOpts.UserLinkLibs), ')');
    if ACheck then
    begin
      U := TLinker.Create();
      try
        U.SetDynamic(Dynamic);
        if Dynamic then
          for I := 0 to Needed.Count - 1 do
            U.AddNeededLib(Needed.Strings[I]);
        U.AddOwnedObject(ParseElfObject(Module, AOutput + '.o'));
        for I := 0 to Paths.Count - 1 do
          U.AddOwnedObject(ReadElfObjectFile(Paths.Strings[I]));
        Theirs := U.LinkToBytes('_start');
      finally
        U.Free();
      end;
      if Mine = Theirs then
        WriteLn(StdErr, 'link: the program is the one upstream''s linker writes, ',
          Length(Mine), ' bytes')
      else
      begin
        N := Length(Mine);
        if Length(Theirs) < N then
          N := Length(Theirs);
        I := 0;
        while (I < N) and (Mine[I] = Theirs[I]) do
          I := I + 1;
        MirWriteProgram(AOutput + '.mine', Mine);
        MirWriteProgram(AOutput + '.up', Theirs);
        Fail('linker: the program differs from upstream''s at byte ' + IntToStr(I) +
          ' (' + IntToStr(Length(Mine)) + ' bytes against ' + IntToStr(Length(Theirs)) +
          '); both are left as ' + AOutput + '.mine and ' + AOutput + '.up');
      end;
    end;
    MirWriteProgram(AOutput, Mine);
    Result := True;
  finally
    Needed.Free();
    Missing.Free();
    Paths.Free();
  end;
end;

procedure WriteObject(const AText, APath: string);
var
  Obj: TMirObject;
begin
  Obj := MirAssemble(AText);
  try
    MirWriteProgram(APath, Obj.ElfBytes());
  finally
    Obj.Free();
  end;
end;

{ Objects on their own: linked here and by upstream's linker, the two
  programs compared, the one written. }
procedure LinkFiles();
var
  L: TMirLinker;
  U: TLinker;
  Missing: TStringList;
  Mine, Theirs, Err: string;
  I: Int;
begin
  L := TMirLinker.Create();
  U := TLinker.Create();
  Missing := TStringList.Create();
  Mine := '';
  Theirs := '';
  Err := '';
  try
    try
      for I := 3 to ParamCount() do
        L.AddFile(ParamStr(I));
      if L.Unresolved(Missing) > 0 then
        Fail('linker: no object defines ' + Missing.Strings[0]);
      Mine := L.Link('_start');
    except
      on E: Exception do
        Fail('linker: ' + E.Message);
    end;
    try
      for I := 3 to ParamCount() do
        U.AddOwnedObject(ReadElfObjectFile(ParamStr(I)));
      Theirs := U.LinkToBytes('_start');
    except
      on E: Exception do
        Err := E.Message;
    end;
    if Err <> '' then
      Fail('linker: upstream''s refuses what is linked here: ' + Err);
    if Mine <> Theirs then
    begin
      MirWriteProgram(ParamStr(2) + '.mine', Mine);
      MirWriteProgram(ParamStr(2) + '.up', Theirs);
      Fail('linker: the program differs from upstream''s; both are left as ' +
        ParamStr(2) + '.mine and ' + ParamStr(2) + '.up');
    end;
    MirWriteProgram(ParamStr(2), Mine);
    WriteLn(StdErr, 'link: the program is the one upstream''s linker writes, ',
      Length(Mine), ' bytes');
  finally
    Missing.Free();
    U.Free();
    L.Free();
  end;
end;

{ The module assembled here and by upstream's assembler: the two objects
  must be the same bytes.  When they are not, both are left beside the
  output (or in the current directory) to be looked at. }
procedure CheckAssembler(const AText, AOutput: string);
var
  Obj: TMirObject;
  Mine, Theirs, Stem: string;
  I, N: Int;
begin
  Obj := nil;
  try
    Obj := MirAssemble(AText);
    Mine := Obj.ElfBytes();
  except
    on E: Exception do
      Fail('assembler: ' + E.Message);
  end;
  Obj.Free();
  Theirs := AssembleToBytes(AText);
  if Mine = Theirs then
  begin
    WriteLn(StdErr, 'asm: the object is the one upstream''s assembler writes, ',
      Length(Mine), ' bytes');
    Exit;
  end;
  N := Length(Mine);
  if Length(Theirs) < N then
    N := Length(Theirs);
  I := 0;
  while (I < N) and (Mine[I] = Theirs[I]) do
    I := I + 1;
  Stem := AOutput;
  if Stem = '' then
    Stem := 'mir-check';
  WriteFile(Stem + '.mine.o', Mine);
  WriteFile(Stem + '.up.o', Theirs);
  Fail('assembler: the object differs from upstream''s at byte ' + IntToStr(I) +
    ' (' + IntToStr(Length(Mine)) + ' bytes against ' + IntToStr(Length(Theirs)) +
    '); both are left as ' + Stem + '.mine.o and ' + Stem + '.up.o');
end;

{ The upstream link driver builds the RTL objects it is missing by running
  the current executable as a compiler (--backend native --assembler
  internal --source <rtl unit> ...).  This binary is not that compiler, so
  such a call is passed on to the upstream compiler built from the pinned
  submodule: $BLAISE_MIR_UPSTREAM, else ../upstream/compiler/target/blaise
  relative to this binary. }
procedure DelegateToUpstream;
var
  Bin, Output: string;
  Args: TStringList;
  I, Code: Int;
begin
  Bin := GetEnvironmentVariable('BLAISE_MIR_UPSTREAM');
  if Bin = '' then
    Bin := IncludeTrailingPathDelimiter(CompilerBinDir()) +
      '../upstream/compiler/target/blaise';
  if not FileExists(Bin) then
    Fail('upstream compiler not found at ' + Bin + '; set $BLAISE_MIR_UPSTREAM');
  Args := TStringList.Create();
  for I := 1 to ParamCount() do
    Args.Add(ParamStr(I));
  Code := RunProcess(Bin, Args, Output);
  Args.Free();
  if Output <> '' then
    Write(StdErr, Output);
  Halt(Code);
end;

procedure AddOnce(AList: TStringList; const AValue: string);
begin
  if AList.IndexOf(AValue) < 0 then
    AList.Add(AValue);
end;

procedure AddTargetDefines(const ATarget: TTargetDesc; ADefines: TStringList);
begin
  case ATarget.OS of
    osFreeBSD: ADefines.Add('FREEBSD');
    osWindows: ADefines.Add('WINDOWS');
    osMacOS:   ADefines.Add('DARWIN');
  else
    ADefines.Add('LINUX');
  end;
  if ATarget.OS <> osWindows then
    ADefines.Add('UNIX');
  if ATarget.CPU = cpuArm64 then
  begin
    ADefines.Add('CPUARM64');
    ADefines.Add('CPUAARCH64');
  end
  else
  begin
    ADefines.Add('CPUX86_64');
    ADefines.Add('CPUAMD64');
  end;
end;

{ True when AUnits can be analysed one whole unit at a time, in list order. }
function OrderValid(AUnits: TObjectList): Boolean;
var
  I, J, K: Int;
  U: TUnit;
  All: TStringList;
begin
  Result := True;
  for I := 0 to AUnits.Count - 1 do
  begin
    U := TUnit(AUnits.Items[I]);
    All := TStringList.Create();
    try
      All.AddStrings(U.UsedUnits);
      All.AddStrings(U.ImplUsedUnits);
      for J := 0 to All.Count - 1 do
        for K := I + 1 to AUnits.Count - 1 do
          if SameText(TUnit(AUnits.Items[K]).Name, All.Strings[J]) then
            Result := False;
    finally
      All.Free();
    end;
  end;
end;

{ Position of the unit named AName in AList, or -1.
  From upstream's Blaise.pas (Copyright (c) 2026 Graeme Geldenhuys,
  Apache-2.0 WITH Swift-exception), unchanged. }
function IndexOfUnit(AList: TObjectList; const AName: string): Int;
var
  I: Int;
begin
  for I := 0 to AList.Count - 1 do
    if SameText(TUnit(AList.Items[I]).Name, AName) then
      Exit(I);
  Result := -1;
end;

{ True when every unit of AUses that is in AList is marked in ADone.
  From upstream's Blaise.pas (same copyright and licence), unchanged. }
function UsesReady(AUses: TStringList; AList: TObjectList; ADone: TList<Boolean>): Boolean;
var
  I, Idx: Int;
begin
  Result := False;
  for I := 0 to AUses.Count - 1 do
  begin
    Idx := IndexOfUnit(AList, AUses.Strings[I]);
    if (Idx >= 0) and not ADone[Idx] then
      Exit;
  end;
  Result := True;
end;

{ The units of a list OrderValid rejects, analysed in phases as upstream's
  driver analyses them (Blaise.pas, AnalyseUnitsInPhases, of which this is
  the part a program needs): a unit's interface once every unit its
  interface uses has had its interface analysed, its implementation once
  every unit its implementation uses has.  The interfaces are exported when
  every unit is analysed, in the order they were analysed; until then each
  is known through a stub, which AStubs keeps alive.  AUnitIfaces receives
  the interfaces in the order of AUnits.

  From upstream's Blaise.pas, Copyright (c) 2026 Graeme Geldenhuys,
  Apache-2.0 WITH Swift-exception.  Changed: the top-level unit, the
  prebuilt objects' hashes and the writing of interface files are left out,
  and the error raised is a plain Exception. }
procedure AnalyseUnitsInPhases(ASemantic: TSemanticAnalyser; AUnits: TObjectList;
  AUnitIfaces: TObjectList; AStubs: TObjectList);
var
  IntfDone, ImplDone: TList<Boolean>;
  IntfOrder: TList<Int>;
  GenSrc, ByIndex, Built: TObjectList;
  Stub, Iface: TUnitInterface;
  U: TUnit;
  I, K: Int;
  Progress: Boolean;
begin
  IntfDone := TList<Boolean>.Create();
  ImplDone := TList<Boolean>.Create();
  IntfOrder := TList<Int>.Create();
  GenSrc := TObjectList.Create(True);
  ByIndex := TObjectList.Create(False);
  Built := TObjectList.Create(False);
  try
    for I := 0 to AUnits.Count - 1 do
    begin
      IntfDone.Add(False);
      ImplDone.Add(False);
      GenSrc.Add(TStringList.Create());
      ByIndex.Add(nil);
    end;
    repeat
      Progress := False;
      for I := 0 to AUnits.Count - 1 do
      begin
        U := TUnit(AUnits.Items[I]);
        if (not IntfDone[I]) and UsesReady(U.UsedUnits, AUnits, IntfDone) then
        begin
          ASemantic.AnalyseUnitInterface(U);
          TStringList(GenSrc.Items[I]).AddStrings(ASemantic.GenericSourceUnits());
          Stub := TUnitInterface.Create(U.Name);
          Stub.UsedUnits.AddStrings(U.UsedUnits);
          Stub.ImplUsedUnits.AddStrings(U.ImplUsedUnits);
          AStubs.Add(Stub);
          ASemantic.RegisterUnitIface(Stub);
          IntfDone[I] := True;
          IntfOrder.Add(I);
          Progress := True;
          Break;
        end;
        if IntfDone[I] and (not ImplDone[I]) and UsesReady(U.ImplUsedUnits, AUnits, IntfDone) then
        begin
          ASemantic.GenericSourceUnits().Clear();
          ASemantic.AnalyseUnitImplementation(U);
          TStringList(GenSrc.Items[I]).AddStrings(ASemantic.GenericSourceUnits());
          ImplDone[I] := True;
          Progress := True;
          Break;
        end;
      end;
    until not Progress;
    for I := 0 to AUnits.Count - 1 do
      if not ImplDone[I] then
        raise Exception.Create('Circular unit dependency: ''' + TUnit(AUnits.Items[I]).Name + '''');
    for K := 0 to IntfOrder.Count - 1 do
    begin
      I := IntfOrder[K];
      U := TUnit(AUnits.Items[I]);
      Iface := ExportUnitInterface(U, Built, ASemantic.GetSymbolTable());
      RecordGenericDepNames(Iface, TStringList(GenSrc.Items[I]));
      ASemantic.RegisterUnitIface(Iface);
      ByIndex.Items[I] := Iface;
      Built.Add(Iface);
    end;
    for I := 0 to AUnits.Count - 1 do
      AUnitIfaces.Add(ByIndex.Items[I]);
  finally
    Built.Free();
    ByIndex.Free();
    GenSrc.Free();
    IntfOrder.Free();
    ImplDone.Free();
    IntfDone.Free();
  end;
end;

{ A library bound by a runtime.* or rtl.* unit does not count as a user
  library: the freestanding kernel leaf replaces it, so it must not force a
  dynamic link.  From upstream's Blaise.pas, IsRTLOwnedUnit (Copyright (c)
  2026 Graeme Geldenhuys, Apache-2.0 WITH Swift-exception). }
function IsRTLOwnedUnit(const AName: string): Boolean;
begin
  Result := (Copy(LowerCase(AName), 0, 8) = 'runtime.') or
            (Copy(LowerCase(AName), 0, 4) = 'rtl.');
end;

procedure CollectLinkLibs(AOpts: TBackendOpts; ALibs: TObjectList; AUser: Boolean);
var
  I: Int;
begin
  if ALibs = nil then
    Exit;
  for I := 0 to ALibs.Count - 1 do
  begin
    AddOnce(AOpts.LinkLibs, TLinkLibDecl(ALibs.Items[I]).LibName);
    if AUser then
      AddOnce(AOpts.UserLinkLibs, TLinkLibDecl(ALibs.Items[I]).LibName);
  end;
end;

var
  MirEnabled, EmitMir, MirReport, MirSymbols: Boolean;
  MirProgramName: string;
  MirHeadSame, MirExtra, MirHeadDiff: Int;
  MirOwn: Boolean;                { --mir-own: the module is written without upstream's backend }
  MirRootUnit: string;            { --mir-unit: the one unit whose object is written; the others are met at the link }
  MirDeclaring: Boolean;          { its first walk: routines are declared, nothing is lowered }
  MirAsmSame, MirAsmDiff: Int;    { routines written in assembly: as upstream copies them, or not }
  MirDebugMode: Boolean;          { the option that turns leak tracking on }
  MirLeakUnit: string;            { the unit leaks are reported under, when it
                                    is not the one being lowered }
  MirCurUnit: string;             { the module whose routines are being lowered }
  MirCurSource: string;           { its source file; empty for the program }
  MirFacts: TDbgFacts;            { --mir-own with --debug-opdf: what the debugger
                                    is told of each routine written here }
  MirFactSeq: Int;
  MirOwnVars: TStringList;        { 'unit|name' for each variable a module declares }
  MirWeakVars: TStringList;       { the names, in small letters, of the module-level
                                    variables declared [Weak] }
  MirClash: TStringList;          { the program's variables named like one of its routines }
  MirProgSym: TSymbolTable;
  MirLabelSame, MirLabelDiff: Int;
  MirLabelSeen: TStringList;
  MirData: TDataWriter;           { the module's data, written from the declarations }
  MirDataFault: string;           { why it could not be written }
  MirPool: TUpstreamStrings;   { routines expected that upstream's text lacks; bound differently }
  MirDataShow: Boolean;   { --mir-data: the report names the data labels and shows the differences }
  MirCheckAsm: Boolean;   { --mir-check-asm: the module's own object is compared with upstream's assembler's }
  MirCheckLink: Boolean;  { --mir-check-link: the program linked here is compared with upstream's linker's }
  MirRootLo: Int;         { under --mir-unit, the first block of data that is the unit's own }
  MirMakes: Boolean;                { build the routines no declaration stands for }
  MirOnly: string;
  MirFrom, MirUpTo, MirSeen: Int;   { --mir-range: the routines, counted in
                                      the order met, the IR may take }
  MirDone, MirSkipped: Int;
  MirHandAsm: Int;                  { routines written in assembly: copied as they are }
  MirMade, MirMadeKept: Int;        { routines no declaration stands for: built, and left }
  MirDebugLines: TStringList;       { with --debug-opdf: 'routine|label=line'
                                      for each line marker the IR emitted }

{ What the debugger is told of a routine written here: where it starts and
  ends, and the label of every statement with its line. }
function TellDebugger(const AName: string; ARoutine: TAsmRoutine; AMarks: TStringList): TDbgFunc;
var
  F: TDbgFunc;
  L: TDbgLine;
  K, At: Int;
  Rec: string;
begin
  F := MirFacts.BeginFunc(AName);
  F.SourceFile := MirCurSource;
  F.EndLabel := '.Ldbg_end_' + IntToStr(MirFactSeq);
  Inc(MirFactSeq);
  ARoutine.DbgEndLbl := F.EndLabel;
  for K := 0 to AMarks.Count - 1 do
  begin
    Rec := AMarks.Strings[K];
    At := Pos('=', Rec);
    L := TDbgLine.Create();
    L.LabelName := Copy(Rec, 0, At);
    L.Line := StrToInt(Copy(Rec, At + 1, Length(Rec))) mod MIR_LINE_COLUMN;
    L.Col := StrToInt(Copy(Rec, At + 1, Length(Rec))) div MIR_LINE_COLUMN;
    F.Lines.Add(L);
  end;
  Result := F;
end;

{ And where each of its variables is in the frame. }
procedure TellVariables(AFunc: TDbgFunc; AFn: TMirFunction; ADecl: TMethodDecl);
var
  I, J: Int;
  VD: TVarDecl;
  D: TMirDebugVar;
  V: TDbgVar;
  Desc: TTypeDesc;
  Sym: TSymbol;
  Owner: TMethodDecl;
begin
  if (ADecl.EnclosingDecl <> nil) and (ADecl.EnclosingDecl is TMethodDecl) then
    AFunc.ParentSymbol := MirRoutineSymbol(TMethodDecl(ADecl.EnclosingDecl));
  if AFn.DebugVars = nil then
    Exit;
  for I := 0 to AFn.DebugVars.Count - 1 do
  begin
    D := TMirDebugVar(AFn.DebugVars.Items[I]);
    if not D.Placed then
      Continue;
    Desc := TTypeDesc(D.Desc);
    if (Desc = nil) and (D.Name = 'Self') and (MirProgSym <> nil) then
    begin
      { Self as its class, so that the debugger can show its fields; in a
        routine nested in a method, the class of that method }
      Owner := ADecl;
      while (Owner <> nil) and (Owner.OwnerTypeName = '') and (Owner.EnclosingDecl <> nil) and
            (Owner.EnclosingDecl is TMethodDecl) do
        Owner := TMethodDecl(Owner.EnclosingDecl);
      if (Owner <> nil) and (Owner.OwnerTypeName <> '') then
      begin
        Sym := MirProgSym.Lookup(Owner.OwnerTypeName);
        if (Sym <> nil) and (Sym.TypeDesc <> nil) then
          Desc := Sym.TypeDesc;
      end;
    end;
    V := AFunc.AddVar(D.Name, Desc, D.Offset);
    V.IsParam := D.IsParam;
    V.IsVarParam := D.IsVarParam;
    V.IsConstParam := D.IsConstParam;
    V.Indirect := D.Indirect;
    { a record's method is handed the record's address.  Upstream leaves
      this out, and its debugger reads the frame as the record. }
    if (D.Name = 'Self') and (Desc <> nil) and (Desc.Kind = tyRecord) then
      V.Indirect := True;
    V.IsOpenArray := D.IsOpen;
    V.HighRbpOffset := D.HighOffset;
  end;
  { a [Weak] local's slot holds a box of the runtime's, and is described so
    (upstream's DbgMarkParams, 770a4128) }
  if ADecl.Body <> nil then
    for I := 0 to ADecl.Body.Decls.Count - 1 do
    begin
      VD := TVarDecl(ADecl.Body.Decls.Items[I]);
      if not VD.IsWeak then
        Continue;
      for J := 0 to VD.Names.Count - 1 do
      begin
        { one a closure shares lives in the environment, and upstream
          describes that one as a plain reference }
        if (ADecl.EnvType <> nil) and (ADecl.EnvType is TRecordTypeDesc) and
           (TRecordTypeDesc(ADecl.EnvType).FindField(VD.Names.Strings[J]) <> nil) then
          Continue;
        V := AFunc.FindVar(VD.Names.Strings[J]);
        if V <> nil then
          V.IsWeak := True;
      end;
    end;
end;

{ Route one routine through the IR: lower it, verify the result, emit its
  body and splice it over the upstream one.  A routine the IR does not cover
  yet keeps its upstream body; the reason goes to the report. }
type
  { Answers the lowering from the assembly upstream produced. }
  TAsmEnv = class(TMirEnv)
  public
    Module: TAsmModule;     { not owned }
    function StringLabel(const AValue: string): string; override;
    function HasSymbol(const AName: string): Boolean; override;
    function WeakGlobal(const AName: string): Boolean; override;
    function GlobalLabel(const AName, ARoutine: string): string; override;
    function ElemHook(const ARoutine: string): string; override;
    function ElemHookFor(const ARoutine, AShape: string): string; override;
    function OwnElemHook(AElem: TTypeDesc): string; override;
    function ItabHook(const ARoutine: string): string; override;
    function ItabFor(AClass, AIntf: TTypeDesc; const ARoutine: string): string; override;
    function ThreadLabel(const AName, ARoutine: string): string; override;
  private
    function LabelOf(const AName, ARoutine: string; AThread: Boolean): string;
    function Checked(const AName, ARoutine: string; AThread: Boolean): string;
  end;

var
  MirElemTypes: TObjectList;        { not owned: the element types a routine
                                      of the program's own is to be made for,
                                      __MirElems_<index> }
  MirOwnHooks: Boolean;             { such routines can be made }
  MirWalked: TStringList;           { the symbols of the routines already met }
  MirUnitNames: TStringList;        { the units of the program, for the labels
                                      of their variables }

{ A literal of the program's own pool; upstream's when the routines no
  declaration stands for are left to it. }
type
  { the pool upstream's text holds, for laying a block beside upstream's }
  TUpstreamStrings = class(TDataStrings)
  public
    Module: TAsmModule;
    Own: Boolean;       { the module has a pool of its own, and no other }
    Sink: Boolean;      { the data being laid out is not written }
    function LabelOf(const AValue: string): string; override;
  end;

function TUpstreamStrings.LabelOf(const AValue: string): string;
begin
  if Sink then
    { data that is laid out and not written: its strings are not pooled }
    Result := '__mir_unwritten'
  else if Own then
    Result := Module.OwnString(AValue)
  else
    Result := Module.StringLabel(AValue);
end;

{ The label of the module-level variable AName as the module being lowered
  sees it: its own variable first (the program's, under a label of its own
  when a routine has the name), else the one the symbol table gives the
  name to, behind its unit's name; '' when the name is no such variable. }
function RuleVarLabel(const AName: string): string;
var
  Sym: TSymbol;
begin
  Result := '';
  if MirOwnVars = nil then
    Exit;
  if SameText(MirCurUnit, MirProgramName) and (MirClash.IndexOf(AName) >= 0) then
    Exit('__pv_' + AName);
  if MirOwnVars.IndexOf(MirCurUnit + '|' + AName) >= 0 then
  begin
    if SameText(MirCurUnit, MirProgramName) then
      Exit(AName);
    Exit(MangleUnitPrefix(MirCurUnit) + AName);
  end;
  if MirProgSym = nil then
    Exit;
  Sym := MirProgSym.Lookup(AName);
  if (Sym <> nil) and (Sym.Kind = skVariable) and (Sym.OwningUnit <> '') then
  begin
    if SameText(Sym.OwningUnit, MirProgramName) then
      Exit(AName);
    Result := MangleUnitPrefix(Sym.OwningUnit) + AName;
  end;
end;

{ The same for a name that may be one half of an interface variable (the
  variable's name and _obj or _itab), or the finished label of a variable
  a class or record declares for itself. }
function RuleLabel(const AName: string): string;
var
  N: Int;
begin
  Result := RuleVarLabel(AName);
  if Result <> '' then
    Exit;
  N := Length(AName);
  if (N > 4) and (Copy(AName, N - 4, 4) = '_obj') then
  begin
    Result := RuleVarLabel(Copy(AName, 0, N - 4));
    if Result <> '' then
      Exit(Result + '_obj');
  end;
  if (N > 5) and (Copy(AName, N - 5, 5) = '_itab') then
  begin
    Result := RuleVarLabel(Copy(AName, 0, N - 5));
    if Result <> '' then
      Exit(Result + '_itab');
  end;
  if (MirData <> nil) and MirData.Has(AName) then
    Result := AName;
end;

procedure NoteVars(ABlock: TBlock; const AUnit: string);
var
  I, J: Int;
  VD: TVarDecl;
begin
  if ABlock = nil then
    Exit;
  for I := 0 to ABlock.Decls.Count - 1 do
  begin
    VD := TVarDecl(ABlock.Decls.Items[I]);
    if VD.IsWeak then
      for J := 0 to VD.Names.Count - 1 do
        MirWeakVars.Add(LowerCase(VD.Names.Strings[J]));
    if VD.ResolvedType = nil then
      Continue;
    for J := 0 to VD.Names.Count - 1 do
      MirOwnVars.Add(AUnit + '|' + VD.Names.Strings[J]);
  end;
end;

function TAsmEnv.StringLabel(const AValue: string): string;
begin
  if MirOwnHooks then
    Result := Module.OwnString(AValue)
  else
    Result := Module.StringLabel(AValue);
end;

{ Upstream gives a module-level variable its bare name, its name behind its
  unit's prefix, or '__pv_' and its name when a routine is called the same.
  Which one is decided by rules private to its backend, so this does not
  decide: it answers when exactly one of those labels exists and no routine
  is called that. }
function TAsmEnv.GlobalLabel(const AName, ARoutine: string): string;
begin
  Result := Self.Checked(AName, ARoutine, False);
end;

function TAsmEnv.ThreadLabel(const AName, ARoutine: string): string;
begin
  Result := Self.Checked(AName, ARoutine, True);
end;

{ The label found by looking at upstream's text, with the one the rule
  gives laid beside it for the report. }
function TAsmEnv.Checked(const AName, ARoutine: string; AThread: Boolean): string;
var
  Rule, Key: string;
begin
  Result := '';
  if not MirOwn then
    Result := Self.LabelOf(AName, ARoutine, AThread);
  Rule := RuleLabel(AName);
  if (Rule <> '') and ((not Module.HasLabel(Rule)) or (Module.Find(Rule) <> nil) or
     (Module.IsThreadLabel(Rule) <> AThread)) then
    Rule := '';
  if MirOwn then
    Exit(Rule);
  if Rule = Result then
  begin
    if Result <> '' then
      Inc(MirLabelSame);
    Exit;
  end;
  Inc(MirLabelDiff);
  Key := AName + ' in ' + ARoutine;
  if MirReport and (MirLabelSeen <> nil) and (MirLabelSeen.IndexOf(Key) < 0) then
  begin
    MirLabelSeen.Add(Key);
    WriteLn(StdErr, 'labeld ', Key, ' (', MirCurUnit, '): "', Rule, '" by rule, "', Result,
      '" from the assembly');
  end;
end;

{ AThread: a thread variable's label is wanted, and no other will do; else
  a thread variable's label is never the answer.  Units may each have a
  variable of the name: then the label is the one, of those, that upstream's
  body of ARoutine names, when it names exactly one. }
function TAsmEnv.LabelOf(const AName, ARoutine: string; AThread: Boolean): string;
var
  I, J: Int;
  C, U: string;
  Found: TStringList;

  procedure Candidate(const ALabel: string);
  begin
    if Module.HasLabel(ALabel) and (Found.IndexOf(ALabel) < 0) and
       (Module.Find(ALabel) = nil) and (Module.IsThreadLabel(ALabel) = AThread) then
      Found.Add(ALabel);
  end;

begin
  Result := '';
  Found := TStringList.Create();
  try
    Candidate(AName);
    Candidate('__pv_' + AName);
    if MirUnitNames <> nil then
      for I := 0 to MirUnitNames.Count - 1 do
      begin
        U := MirUnitNames.Strings[I];
        C := '';
        for J := 0 to Length(U) - 1 do
          if Copy(U, J, 1) = '.' then
            C := C + '_'
          else
            C := C + Copy(U, J, 1);
        Candidate(C + '_' + AName);
      end;
    if Found.Count = 1 then
      Result := Found.Strings[0]
    else if Found.Count > 1 then
      for I := 0 to Found.Count - 1 do
        if Module.RoutineNames(ARoutine, Found.Strings[I]) then
        begin
          if Result <> '' then
            Exit('');
          Result := Found.Strings[I];
        end;
  finally
    Found.Free();
  end;
end;

function TAsmEnv.OwnElemHook(AElem: TTypeDesc): string;
var
  I: Int;
begin
  Result := '';
  if (not MirOwnHooks) or (MirElemTypes = nil) or (AElem = nil) then
    Exit;
  I := MirElemTypes.IndexOf(AElem);
  if I < 0 then
  begin
    MirElemTypes.Add(AElem);
    I := MirElemTypes.Count - 1;
  end;
  Result := '__MirElems_' + IntToStr(I);
end;

{ Upstream numbers these routines as its backend meets the types, which
  nothing outside it can repeat: the number is read from the body it made. }
function TAsmEnv.ElemHook(const ARoutine: string): string;
begin
  Result := Module.OnlySymbolIn(ARoutine, '__DynElems_');
end;

{ When the routine resizes arrays of more than one record type, the routine
  for each is told by what it does: two that release the same places of
  elements of the same size do the same thing. }
function TAsmEnv.ElemHookFor(const ARoutine, AShape: string): string;
begin
  Result := Module.ElemHookWithShape(ARoutine, AShape);
end;

{ The table's name joins the class's and the interface's as upstream's
  backend spells them: read from the body it made, not spelled again. }
function TAsmEnv.ItabHook(const ARoutine: string): string;
begin
  Result := Module.OnlySymbolIn(ARoutine, 'itab_');
end;

{ Whether upstream's text has the routine ASym, which the walk expects and
  would bind with ABind ('.globl', '.weak', '' for none).  The report counts
  the routines expected and absent, and those bound another way: with none
  of either, the walk alone says which routines a module has. }
function MirHave(AModule: TAsmModule; const ASym, ABind: string; AFramed: Boolean): Boolean;
begin
  if MirOwn then
  begin
    if not MirDeclaring then
      Exit(AModule.Find(ASym) <> nil);
    { an instance of a generic type may be listed by more than one unit }
    if AModule.Find(ASym) = nil then
      AModule.Declare(ASym, ABind, AFramed);
    Exit(False);
  end;
  Result := AModule.Find(ASym) <> nil;
  if not Result then
  begin
    Inc(MirExtra);
    if MirReport then
      WriteLn(StdErr, 'extra ', ASym);
    Exit;
  end;
  if AModule.HeadOf(ASym) <> ABind then
  begin
    Inc(MirHeadDiff);
    if MirReport then
      WriteLn(StdErr, 'headd ', ASym, ': "', ABind, '" here, "', AModule.HeadOf(ASym), '" upstream');
  end
  else if (AModule.Find(ASym).StartLbl <> '') <> AFramed then
  begin
    Inc(MirHeadDiff);
    if MirReport then
      WriteLn(StdErr, 'headd ', ASym, ': in the unwind table for one and not the other');
  end
  else
    Inc(MirHeadSame);
end;

{ How a routine with a body is bound: not at all when only its own module
  calls it; weakly when every object that uses it carries a copy (an
  instance of something generic, a routine of a unit whose symbols have no
  unit name). }
function RoutineBind(ADecl: TMethodDecl; const ASym: string; AExported: Boolean): string;
begin
  Result := '';
  if not AExported then
    Exit;
  if (Pos('<', ADecl.OwnerTypeName) >= 0) or (Pos('<', ADecl.Name) >= 0) or
     ((ADecl.OwningUnit <> '') and IsUnmangledUnit(ADecl.OwningUnit) and (ASym <> '_start')) then
    Result := '.weak'
  else
    Result := '.globl';
end;

{ The table is named after the class and the interface; the one upstream's
  body names, when it names one, is laid beside for the report. }
function TAsmEnv.ItabFor(AClass, AIntf: TTypeDesc; const ARoutine: string): string;
var
  Rule: string;
begin
  Result := '';
  if not MirOwn then
    Result := Module.OnlySymbolIn(ARoutine, 'itab_');
  Rule := '';
  if (MirData <> nil) and (AClass <> nil) and (AIntf <> nil) and (AClass.Kind = tyClass) and
     (AIntf.Kind = tyInterface) then
  begin
    Rule := 'itab_' + ClassTypeSym(MirProgramName, AClass) + '_' +
      ClassTypeSym(MirProgramName, AIntf);
    if not MirData.Has(Rule) then
      Rule := '';
  end;
  if Result = '' then
    Exit(Rule);
  if Rule = Result then
    Inc(MirLabelSame)
  else
  begin
    Inc(MirLabelDiff);
    if MirReport then
      WriteLn(StdErr, 'labeld the interface table in ', ARoutine, ': "', Rule, '" by rule, "',
        Result, '" from the assembly');
  end;
end;

function TAsmEnv.HasSymbol(const AName: string): Boolean;
begin
  Result := Module.HasLabel(AName);
end;

{ A module-level variable of this name is declared [Weak] somewhere in the
  program: its word is a box of the runtime's, not the object. }
function TAsmEnv.WeakGlobal(const AName: string): Boolean;
var
  N: string;
begin
  N := LowerCase(AName);
  Result := (MirWeakVars <> nil) and
    ((MirWeakVars.IndexOf(N) >= 0) or
     ((Length(N) > 4) and (Copy(N, Length(N) - 4, 4) = '_obj') and
      (MirWeakVars.IndexOf(Copy(N, 0, Length(N) - 4)) >= 0)) or
     ((Length(N) > 5) and (Copy(N, Length(N) - 5, 5) = '_itab') and
      (MirWeakVars.IndexOf(Copy(N, 0, Length(N) - 5)) >= 0)));
end;

{ A routine built without a declaration takes the place of upstream's.  The
  function is freed here. }
procedure MirInstall(Fn: TMirFunction; AModule: TAsmModule; ACPU: TTargetCPU;
  AAdd: Boolean = False);
var
  Errs, Body, Marks: TStringList;
  Unw: TUnwRoutine;
  Why, Name: string;
  K: Int;
begin
  Why := '';
  Name := Fn.Name;
  Body := TStringList.Create();
  try
    try
      Errs := TStringList.Create();
      MirVerifyFunction(Fn, Errs);
      if Errs.Count > 0 then
        Fail('the making of ' + Name + ' produced invalid IR:' + LineEnding +
          Errs.Text + MirFunctionText(Fn));
      Errs.Free();
      MirDropDeadArc(Fn);
      { a debugger shows a variable from the routine's first line: the
        copy that gives it its first value stays }
      if Fn.DebugVars = nil then
        MirDropDeadCopies(Fn);
      if MirOpt and (Fn.DebugVars = nil) then
        MirOptimise(Fn);
      if AAdd then
      begin
        { a routine upstream's text has no place for: after all of it }
        Unw := TUnwRoutine.Create();
        EmitX86_64(Fn, 1000000 + MirMade, Body, Unw);
        if not Unw.IsEmpty() then
          Fail('the routine ' + Name + ' made here owns managed values');
        Unw.Free();
        AModule.AddRoutine(Name, Body);
        if EmitMir then
          WriteLn(MirFunctionText(Fn));
      end
      else if AModule.Find(Name) = nil then
        Why := 'no routine ' + Name + ' in the upstream assembly'
      else if ACPU <> cpuX86_64 then
        Why := 'no emitter for this CPU yet'
      else
      begin
        Unw := TUnwRoutine.Create();
        Marks := TStringList.Create();
        try
          if MirDebugLines <> nil then
            EmitX86_64(Fn, 1000000 + MirMade, Body, Unw, Marks)
          else
            EmitX86_64(Fn, 1000000 + MirMade, Body, Unw);
          { upstream's has no frame and no place in the unwind table: an
            exception that crosses it cleans nothing there either }
          if AModule.Find(Name).StartLbl = '' then
          begin
            Unw.Free();
            Unw := nil;
          end;
          AModule.ReplaceRoutine(Name, Body, Unw);
          for K := 0 to Marks.Count - 1 do
            MirDebugLines.Add(Name + '|' + Marks.Strings[K]);
          { of the routines made here upstream describes the program's body
            alone: not a unit's sections }
          if (MirFacts <> nil) and (Name = 'main') then
            TellDebugger(Name, AModule.Find(Name), Marks).ParentSymbol := '';
        finally
          Marks.Free();
        end;
        if EmitMir then
          WriteLn(MirFunctionText(Fn));
      end;
    except
      on E: EMirEmitUnsupported do
        Why := 'emitter: ' + E.Message;
      on E: ESpliceError do
        Why := E.Message;
    end;
  finally
    Body.Free();
    Fn.Free();
  end;
  if Why = '' then
  begin
    Inc(MirMade);
    if MirReport then
      WriteLn(StdErr, 'made  ', Name);
  end
  else
  begin
    Inc(MirMadeKept);
    if MirReport then
      WriteLn(StdErr, 'keepm ', Name, ': ', Why);
  end;
end;

type
  { A cleanup that waits for the routines to be written: upstream writes
    the cleanups after the program's body, and a module of ours that puts
    them anywhere else would have a debugger, asked for the line of an
    address in one, answer with a line of another file. }
  TLaterCleanup = class
  public
    Stem, InUnit: string;
    Desc: TRecordTypeDesc;
    Weak: Boolean;
  end;

var
  MirLater: TObjectList;          { owned TLaterCleanup; nil when none waits }

{ The cleanup of a class, or of the record of variables a routine shares
  with its closures, when upstream emitted one under this name here. }
procedure MirCleanup(const AStem: string; AType: TRecordTypeDesc; AModule: TAsmModule;
  ACPU: TTargetCPU; AWeak: Boolean);
var
  Sym, Destroy, B: string;
  Later: TLaterCleanup;
begin
  if (not MirMakes) or (MirOnly <> '') then
    Exit;
  Sym := '_FieldCleanup_' + AStem;
  if MirWalked.IndexOf(Sym) >= 0 then
    Exit;
  if MirLater <> nil then
  begin
    Later := TLaterCleanup.Create();
    Later.Stem := AStem;
    Later.InUnit := MirCurUnit;
    Later.Desc := AType;
    Later.Weak := AWeak;
    MirLater.Add(Later);
    Exit;
  end;
  B := '.globl';
  if AWeak then
    B := '.weak';
  if not MirHave(AModule, Sym, B, False) then
    Exit;
  MirWalked.Add(Sym);
  Destroy := CleanupDestroySymbol(AType);
  MirInstall(SynthFieldCleanup(Sym, AType, Destroy), AModule, ACPU);
end;

{ The stem of a class's symbols: behind its unit's name when the unit
  declares it, as upstream has it; found by asking which was emitted. }
function CleanupStem(AType: TTypeDesc; AModule: TAsmModule): string;
begin
  if Pos('<', AType.Name) >= 0 then
    Result := CodegenMangle(AType.Name)
  else
    Result := ClassOwnerPrefix(MirProgramName, AType.OwningUnit) + CodegenMangle(AType.Name);
end;

procedure MirLeft(const AName, AWhy: string);
begin
  Inc(MirMadeKept);
  if MirReport then
    WriteLn(StdErr, 'keepm ', AName, ': ', AWhy);
end;

{ Statements that are no routine's body, between what APlan does before and
  after, take the place of upstream's routine APlan names.  False when the
  routine stays upstream's. }
function MirSectionBody(APlan: TSectionPlan; AStmts: TObjectList; AModule: TAsmModule;
  ACPU: TTargetCPU; const ABind: string): Boolean;
var
  Env: TAsmEnv;
  Fn: TMirFunction;
  Why: string;
begin
  Result := False;
  if not MirHave(AModule, APlan.Name, ABind, APlan.IsMain) then
    Exit;
  MirWalked.Add(APlan.Name);
  Why := '';
  Fn := nil;
  Env := TAsmEnv.Create();
  Env.Module := AModule;
  Env.WantLines := MirDebugLines <> nil;
  Env.TrackLeaks := MirDebugMode;
  Env.LeakUnit := MirCurUnit;
  try
    try
      Fn := LowerSection(AStmts, APlan, Env);
    except
      on E: EMirUnsupported do
        Why := E.Message;
    end;
  finally
    Env.Free();
  end;
  if Why <> '' then
  begin
    MirLeft(APlan.Name, Why);
    Exit;
  end;
  MirInstall(Fn, AModule, ACPU);
  Result := AModule.Find(APlan.Name).Replaced;
end;

{ Whether the unit's code and data are written into this module.  Under
  --mir-unit only the unit asked for is; the units it uses are objects of
  their own. }
function UnitIsOurs(const AUnit: string): Boolean;
begin
  Result := (MirRootUnit = '') or SameText(MirRootUnit, AUnit);
end;

function UnitBind(const AUnit: string): string;
begin
  if IsUnmangledUnit(AUnit) then
    Result := '.weak'
  else
    Result := '.globl';
end;

function UnitSymbol(const AUnit: string): string;
begin
  Result := CodegenMangle(AUnit);
end;

{ The static variables of generic instances a unit, or the program, has to
  tell the runtime of before its own code runs (upstream's
  EmitGenStaticRegistrations). }
procedure PlanStaticRegistrations(APlan: TSectionPlan; AInstances, ARecInstances: TObjectList);

  procedure Fields(AFields: TObjectList);
  var
    J: Int;
    F: TFieldDecl;
    Slot: string;
  begin
    if AFields = nil then
      Exit;
    for J := 0 to AFields.Count - 1 do
    begin
      F := TFieldDecl(AFields.Items[J]);
      if not GenericStaticNeedsRelease(F) then
        Continue;
      Slot := F.ClassVarEmitName;
      if F.ResolvedType.Kind = tyInterface then
        Slot := Slot + '_obj';
      APlan.AddCallSyms(APlan.Pre, '_StaticSlotRegister', Slot, F.ClassVarEmitName + '_release');
    end;
  end;

var
  I: Int;
begin
  if AInstances <> nil then
    for I := 0 to AInstances.Count - 1 do
      if TGenericInstance(AInstances.Items[I]).ClassDef <> nil then
        Fields(TGenericInstance(AInstances.Items[I]).ClassDef.Fields);
  if ARecInstances <> nil then
    for I := 0 to ARecInstances.Count - 1 do
      if TGenericRecordInstance(ARecInstances.Items[I]).RecordDef <> nil then
        Fields(TGenericRecordInstance(ARecInstances.Items[I]).RecordDef.Fields);
end;

{ The releases of the module-level variables ABlock declares, as the routine
  ARoutine does them at the program's end.  False when a label is not
  certain. }
function PlanBlockReleases(APlan: TSectionPlan; ABlock: TBlock; const ARoutine: string;
  AUnit: Boolean; AModule: TAsmModule): Boolean;
var
  I, J: Int;
  VD: TVarDecl;
  Env: TAsmEnv;
  Lbl, N: string;
begin
  Result := True;
  if ABlock = nil then
    Exit;
  Env := TAsmEnv.Create();
  Env.Module := AModule;
  try
    for I := 0 to ABlock.Decls.Count - 1 do
    begin
      VD := TVarDecl(ABlock.Decls.Items[I]);
      if (VD.ResolvedType = nil) or VD.IsThreadVar then
        Continue;
      { what is not retained is left alone, in a unit and, since upstream
        88717c9a, in the program too }
      if VD.IsUnretained then
        Continue;
      if ArcScopeExitReleaseKind(VD.ResolvedType) = arkNone then
        Continue;
      for J := 0 to VD.Names.Count - 1 do
      begin
        N := VD.Names.Strings[J];
        if VD.ResolvedType.Kind = tyInterface then
          N := N + '_obj';
        Lbl := Env.GlobalLabel(N, ARoutine);
        if Lbl = '' then
          Exit(False);
        APlan.AddGlobalRelease(APlan.Post, Lbl, VD.ResolvedType, VD.IsWeak);
      end;
    end;
  finally
    Env.Free();
  end;
end;

{ The same for the static variables of the classes and records ABlock
  declares, which the program's teardown gives up. }
procedure PlanClassVarReleases(APlan: TSectionPlan; ABlock: TBlock);
var
  I, J: Int;
  TD: TTypeDecl;
  Fields: TObjectList;
  F: TFieldDecl;
  Lbl: string;
begin
  if ABlock = nil then
    Exit;
  for I := 0 to ABlock.TypeDecls.Count - 1 do
  begin
    TD := TTypeDecl(ABlock.TypeDecls.Items[I]);
    Fields := nil;
    if TD.Def is TClassTypeDef then
      Fields := TClassTypeDef(TD.Def).Fields
    else if TD.Def is TRecordTypeDef then
      Fields := TRecordTypeDef(TD.Def).Fields;
    if Fields = nil then
      Continue;
    for J := 0 to Fields.Count - 1 do
    begin
      F := TFieldDecl(Fields.Items[J]);
      if (not F.IsClassVar) or (F.ClassVarEmitName = '') or (F.ResolvedType = nil) then
        Continue;
      { as for a module's variable: an [Unretained] one is left alone and
        a [Weak] one is cleared through the runtime (upstream b8dbfdb8) }
      if F.IsUnretained then
        Continue;
      Lbl := F.ClassVarEmitName;
      if F.ResolvedType.Kind = tyInterface then
        Lbl := Lbl + '_obj';
      APlan.AddGlobalRelease(APlan.Post, Lbl, F.ResolvedType, F.IsWeak);
    end;
  end;
end;

{ The routines the runtime calls, after every unit's end, to give up the
  static variables of generic instances: the value released as the
  program's end releases a variable, then every byte zero, so that a second
  call does nothing (upstream's EmitGenStaticReleaseRoutines). }
procedure MirStaticReleases(AInstances, ARecInstances: TObjectList; AModule: TAsmModule;
  ACPU: TTargetCPU);

  procedure Fields(AFields: TObjectList);
  var
    J, Size: Int;
    F: TFieldDecl;
    N: string;
    T: TTypeDesc;
    Plan: TSectionPlan;
  begin
    if AFields = nil then
      Exit;
    for J := 0 to AFields.Count - 1 do
    begin
      F := TFieldDecl(AFields.Items[J]);
      if (not F.IsClassVar) or (F.ClassVarEmitName = '') or (F.ResolvedType = nil) or
         (not GenericStaticNeedsRelease(F)) then
        Continue;
      N := F.ClassVarEmitName;
      T := F.ResolvedType;
      if (MirWalked.IndexOf(N + '_release') >= 0) or not MirHave(AModule, N + '_release', '.weak', False) then
        Continue;
      MirWalked.Add(N + '_release');
      Plan := TSectionPlan.Create(N + '_release', False);
      try
        if T.Kind = tyInterface then
        begin
          Plan.AddGlobalRelease(Plan.Post, N + '_obj', T, False);
          Plan.AddZero(Plan.Post, N + '_obj', 8);
          Plan.AddZero(Plan.Post, N + '_itab', 8);
        end
        else
        begin
          Plan.AddGlobalRelease(Plan.Post, N, T, False);
          if T.Kind in [tyRecord, tyStaticArray] then
            Size := T.RawSize()
          else if (T.Kind = tyProcedural) and
                  (TProceduralTypeDesc(T).IsMethodPtr or TProceduralTypeDesc(T).IsReference) then
            Size := 16
          else
            Size := 8;
          Plan.AddZero(Plan.Post, N, Size);
        end;
        MirInstall(SynthPlain(Plan), AModule, ACPU);
      finally
        Plan.Free();
      end;
    end;
  end;

var
  I: Int;
begin
  if (not MirMakes) or (MirOnly <> '') then
    Exit;
  if AInstances <> nil then
    for I := 0 to AInstances.Count - 1 do
      if TGenericInstance(AInstances.Items[I]).ClassDef <> nil then
        Fields(TGenericInstance(AInstances.Items[I]).ClassDef.Fields);
  if ARecInstances <> nil then
    for I := 0 to ARecInstances.Count - 1 do
      if TGenericRecordInstance(ARecInstances.Items[I]).RecordDef <> nil then
        Fields(TGenericRecordInstance(ARecInstances.Items[I]).RecordDef.Fields);
end;

{ The routines that give up a thread's copy of the thread variables ABlock
  declares, for those upstream emitted one for. }
procedure MirThreadFinis(ABlock: TBlock; const AUnit: string; AModule: TAsmModule;
  ACPU: TTargetCPU);
var
  I, J, K: Int;
  VD: TVarDecl;
  Lbl, Sym: string;
begin
  if (ABlock = nil) or (not MirMakes) or (MirOnly <> '') then
    Exit;
  for I := 0 to ABlock.Decls.Count - 1 do
  begin
    VD := TVarDecl(ABlock.Decls.Items[I]);
    if (not VD.IsThreadVar) or (VD.ResolvedType = nil) or
       (ArcScopeExitReleaseKind(VD.ResolvedType) = arkNone) then
      Continue;
    for J := 0 to VD.Names.Count - 1 do
    begin
      { the variable's label: behind its unit's name, bare for the
        program's and the runtime's, and one of its own for a program
        variable named like one of the program's routines }
      if AUnit <> '' then
        Lbl := MangleUnitPrefix(AUnit) + VD.Names.Strings[J]
      else
      begin
        Lbl := VD.Names.Strings[J];
        for K := 0 to ABlock.ProcDecls.Count - 1 do
          if (TMethodDecl(ABlock.ProcDecls.Items[K]).OwnerTypeName = '') and
             SameText(TMethodDecl(ABlock.ProcDecls.Items[K]).Name, VD.Names.Strings[J]) then
            Lbl := '__pv_' + VD.Names.Strings[J];
      end;
      Sym := '_tvf_' + Lbl;
      if (MirWalked.IndexOf(Sym) >= 0) or not MirHave(AModule, Sym, '', False) then
        Continue;
      MirWalked.Add(Sym);
      if VD.ResolvedType.Kind = tyInterface then
        Lbl := Lbl + '_obj';
      MirInstall(SynthThreadFini(Sym, Lbl, VD.ResolvedType, VD.IsWeak, VD.IsUnretained),
        AModule, ACPU);
    end;
  end;
end;

{ The routines that are sections: each unit's initialization and
  finalization, the program's main and its teardown. }
procedure MirSections(AProg: TProgram; AUnits: TObjectList; AModule: TAsmModule;
  const ATarget: TTargetDesc);
var
  I: Int;
  U: TUnit;
  Plan, Tear: TSectionPlan;
  Inits, Finis: TStringList;
  MainOurs: Boolean;
begin
  if (not MirMakes) or (MirOnly <> '') then
    Exit;
  Inits := TStringList.Create();
  Finis := TStringList.Create();
  try
    if AUnits <> nil then
      for I := 0 to AUnits.Count - 1 do
      begin
        U := TUnit(AUnits.Items[I]);
        if not UnitIsOurs(U.Name) then
          Continue;
        MirCurUnit := U.Name;
        if MirDeclaring then
        begin
          if UnitNeedsInit(U) then
            MirHave(AModule, UnitSymbol(U.Name) + '_init', '.globl', False);
          if UnitNeedsFini(U) then
            MirHave(AModule, UnitSymbol(U.Name) + '_fini', UnitBind(U.Name), False);
          Continue;
        end;
        if UnitNeedsInit(U) then
        begin
          Inits.Add(UnitSymbol(U.Name) + '_init');
          Plan := TSectionPlan.Create(UnitSymbol(U.Name) + '_init', False);
          try
            PlanStaticRegistrations(Plan, U.GenericInstances, U.GenericRecordInstances);
            { a unit's start is always strong, whatever its routines are }
            MirSectionBody(Plan, U.InitStmts, AModule, ATarget.CPU, '.globl');
          finally
            Plan.Free();
          end;
        end;
        if UnitNeedsFini(U) then
        begin
          Finis.Add(UnitSymbol(U.Name) + '_fini');
          Plan := TSectionPlan.Create(UnitSymbol(U.Name) + '_fini', False);
          try
            if PlanBlockReleases(Plan, U.IntfBlock, Plan.Name, True, AModule) and
               PlanBlockReleases(Plan, U.ImplBlock, Plan.Name, True, AModule) then
              MirSectionBody(Plan, U.FinalStmts, AModule, ATarget.CPU, UnitBind(U.Name))
            else if AModule.Find(Plan.Name) <> nil then
              MirLeft(Plan.Name, 'a variable whose label is not certain');
          finally
            Plan.Free();
          end;
        end;
      end;

    { a unit on its own has no main: the program that is linked with it has }
    if MirRootUnit <> '' then
      Exit;
    { main: the runtime is set up, every unit initialised in order, the
      teardown handed over; then the program's statements }
    MirCurUnit := AProg.Name;
    if MirDeclaring then
    begin
      MirHave(AModule, 'main', '.globl', True);
      MirHave(AModule, 'blaise_program_teardown', '', False);
      Exit;
    end;
    Plan := TSectionPlan.Create('main', True);
    Tear := TSectionPlan.Create('blaise_program_teardown', False);
    try
      Plan.AddCallArgs(Plan.Pre, '_SetArgs');
      Plan.AddCall(Plan.Pre, '_BlaiseInit');
      if MirOwn then
      else if AModule.RoutineNames('main', '_UnwindInit') <> (not GNoUnwindTables) then
        MirLeft('main', 'whether the unwind tables are handed over is not what the options say')
      else if AModule.RoutineNames('main', '_LeakTrackerEnable') <> MirDebugMode then
        MirLeft('main', 'whether leaks are tracked is not what the options say');
      if not GNoUnwindTables then
        Plan.AddCallSyms(Plan.Pre, '_UnwindInit', '__start_blaise_unwind', '__stop_blaise_unwind');
      Plan.AddCall(Plan.Pre, PlatformLayoutInitSym(ATarget));
      for I := 0 to Inits.Count - 1 do
        Plan.AddCall(Plan.Pre, Inits.Strings[I]);
      PlanStaticRegistrations(Plan, AProg.GenericInstances, AProg.GenericRecordInstances);
      Plan.AddCallSyms(Plan.Pre, '_SetProgramTeardown', Tear.Name, '');
      if MirDebugMode then
        Plan.AddCall(Plan.Pre, '_LeakTrackerEnable');
      Plan.AddCall(Plan.Post, '_RunProgramTeardown');
      MainOurs := MirSectionBody(Plan, AProg.Block.Stmts, AModule, ATarget.CPU, '.globl');

      { the teardown: the main thread's thread variables, the program's
        own variables, each unit's end last initialised first, the static
        variables of generic instances }
      if MirHave(AModule, Tear.Name, '', False) then
      begin
        MirWalked.Add(Tear.Name);
        Tear.AddCall(Tear.Pre, '_ThreadVarsRelease');
        { the static variables of the units' classes: no unit's end gives
          them up, and upstream met them before the program's variables }
        if AUnits <> nil then
          for I := 0 to AUnits.Count - 1 do
          begin
            PlanClassVarReleases(Tear, TUnit(AUnits.Items[I]).IntfBlock);
            PlanClassVarReleases(Tear, TUnit(AUnits.Items[I]).ImplBlock);
          end;
        if not PlanBlockReleases(Tear, AProg.Block, Tear.Name, False, AModule) then
          MirLeft(Tear.Name, 'a variable whose label is not certain')
        else
        begin
          { the static variables of the program's classes come after its
            variables: upstream registers them later }
          PlanClassVarReleases(Tear, AProg.Block);
          if (not MirOwn) and (Tear.ReleaseLabels(Tear.Post) <> AModule.ReleaseTargets(Tear.Name)) then
            MirLeft(Tear.Name, 'releases' + Tear.ReleaseLabels(Tear.Post) + ' where upstream has' +
              AModule.ReleaseTargets(Tear.Name))
          else if not MainOurs then
            MirLeft(Tear.Name, 'main is upstream''s')
          else
          begin
            for I := Finis.Count - 1 downto 0 do
              Tear.AddCall(Tear.Post, Finis.Strings[I]);
            Tear.AddCall(Tear.Post, '_StaticSlotsRelease');
            MirInstall(SynthPlain(Tear), AModule, ATarget.CPU);
          end;
        end;
      end;
    finally
      Plan.Free();
      Tear.Free();
    end;
  finally
    Inits.Free();
    Finis.Free();
  end;
end;

{ Write the data of the classes and interfaces from the declarations and lay
  each block beside upstream's: the report says which are the same, which
  differ, and which labels of upstream's text nothing here writes yet. }
procedure MirDataCheck(AModule: TAsmModule);
var
  W: TDataWriter;
  Others: TStringList;
  I, Same, Differ, Absent, Unwritten: Int;
  Theirs: string;
begin
  W := MirData;
  if W = nil then
  begin
    WriteLn(StdErr, 'dataf ', MirDataFault);
    Exit;
  end;
  Others := nil;
  try
    Same := 0;
    Differ := 0;
    Absent := 0;
    Unwritten := 0;
    for I := 0 to W.Count() - 1 do
    begin
      Theirs := AModule.DataBlock(W.Block(I).Name);
      if Theirs = '' then
      begin
        Inc(Absent);
        WriteLn(StdErr, 'datax ', W.Block(I).Name);
      end
      else if Theirs = W.Block(I).Text() then
        Inc(Same)
      else
      begin
        Inc(Differ);
        WriteLn(StdErr, 'datad ', W.Block(I).Name);
        if MirDataShow then
        begin
          WriteLn(StdErr, '--- upstream');
          WriteLn(StdErr, Theirs);
          WriteLn(StdErr, '--- here');
          WriteLn(StdErr, W.Block(I).Text());
        end;
      end;
    end;
    Others := AModule.OtherLabels();
    for I := 0 to Others.Count - 1 do
      if not W.Has(Others.Strings[I]) then
      begin
        Inc(Unwritten);
        if MirDataShow then
          WriteLn(StdErr, 'datau ', Others.Strings[I]);
      end;
    WriteLn(StdErr, Others.Count, ' label(s) of data in the assembly: ', Same,
      ' written the same here, ', Differ, ' written differently, ', Unwritten,
      ' not written here; ', Absent, ' written here that the assembly lacks');
  finally
    Others.Free();
  end;
end;

{ The body of a routine written in assembly is the text of its statements.
  Beside upstream's text it is compared with what upstream copied; in a
  module of the program's own it is the routine's body. }
procedure MirAsmBody(ADecl: TMethodDecl; const ASym: string; AModule: TAsmModule);
var
  Lines, Marks: TStringList;
  I: Int;
  Mine: string;
begin
  Lines := TStringList.Create();
  try
    for I := 0 to ADecl.Body.Stmts.Count - 1 do
    begin
      if not (ADecl.Body.Stmts.Items[I] is TAsmStmt) then
        Fail('the routine ' + ASym + ', which builds its own frame, has a statement that is not assembly');
      { the text as it was written, line ends and all, as upstream copies it }
      Lines.Add(TAsmStmt(ADecl.Body.Stmts.Items[I]).Code);
    end;
    if MirOwn then
    begin
      if (MirFacts <> nil) and (ADecl.Body.Stmts.Count > 0) then
      begin
        { for a debugger: where the routine is and where its text begins.
          Its arguments are not described: it has no frame to find them in. }
        Marks := TStringList.Create();
        try
          Marks.Add('.Lmirasm' + IntToStr(MirFactSeq) + '=' +
            IntToStr(TASTStmt(ADecl.Body.Stmts.Items[0]).Line +
              Int64(TASTStmt(ADecl.Body.Stmts.Items[0]).Col) * MIR_LINE_COLUMN));
          Lines.Insert(0, '.Lmirasm' + IntToStr(MirFactSeq) + ':' + #10);
          AModule.ReplaceRoutine(ASym, Lines, nil);
          TellDebugger(ASym, AModule.Find(ASym), Marks).ParentSymbol := '';
        finally
          Marks.Free();
        end;
      end
      else
        AModule.ReplaceRoutine(ASym, Lines, nil);
    end
    else
    begin
      Mine := '';
      for I := 0 to Lines.Count - 1 do
        Mine := Mine + Lines.Strings[I] + #10;
      if Mine = AModule.BodyText(ASym) then
        Inc(MirAsmSame)
      else
      begin
        Inc(MirAsmDiff);
        if MirReport then
          WriteLn(StdErr, 'asmd  ', ASym);
      end;
    end;
  finally
    Lines.Free();
  end;
end;

procedure MirRoutine(ADecl: TMethodDecl; AModule: TAsmModule; ACPU: TTargetCPU;
  AExported: Boolean);
var
  Fn: TMirFunction;
  Errs, Body: TStringList;
  Target: TAsmRoutine;
  Unw: TUnwRoutine;
  Why, Shown: string;
  Env: TAsmEnv;
  Marks: TStringList;
  K: Int;
begin
  if (MirOnly <> '') and (not SameText(MirOnly, ADecl.Name)) then
    Exit;
  if ADecl.Body = nil then
    Exit;   { a forward or interface declaration: the definition follows }
  { a generic routine as written is a model: code exists for its instances }
  if (ADecl.TypeParams <> nil) or (ADecl.OwnerTypeParams <> nil) then
    Exit;
  { an instance of a generic type may be listed by more than one unit }
  Shown := MirRoutineSymbol(ADecl);
  if MirWalked.IndexOf(Shown) >= 0 then
    Exit;
  MirWalked.Add(Shown);
  { the routines declared inside this one are routines of their own, and
    come before it, as upstream writes them: a debugger that is asked for
    the line of a routine's first instructions answers with the nearest
    line below, which is then one of the same file }
  if ADecl.Body.ProcDecls <> nil then
    for K := 0 to ADecl.Body.ProcDecls.Count - 1 do
      MirRoutine(TMethodDecl(ADecl.Body.ProcDecls.Items[K]), AModule, ACPU, False);
  MirHave(AModule, Shown, RoutineBind(ADecl, Shown, AExported), not ADecl.NoStackFrame);
  { what the routine shares with its closures has a cleanup of its own }
  if (ADecl.EnvType is TRecordTypeDesc) and (not ADecl.IsAnonThunk) then
    MirCleanup(CodegenMangle(TRecordTypeDesc(ADecl.EnvType).Name),
      TRecordTypeDesc(ADecl.EnvType), AModule, ACPU, False);
  if ADecl.BlockEnvTypes <> nil then
    for K := 0 to ADecl.BlockEnvTypes.Count - 1 do
      MirCleanup(CodegenMangle(TRecordTypeDesc(ADecl.BlockEnvTypes.Items[K]).Name),
        TRecordTypeDesc(ADecl.BlockEnvTypes.Items[K]), AModule, ACPU, False);
  if MirDeclaring then
    Exit;
  if ADecl.NoStackFrame then
  begin
    { written in assembly, frame and all: there is nothing to generate,
      and the text stays as it is }
    MirAsmBody(ADecl, Shown, AModule);
    Inc(MirHandAsm);
    if MirReport then
      WriteLn(StdErr, 'asm   ', Shown);
    Exit;
  end;
  Inc(MirSeen);
  if (MirSeen <= MirFrom) or (MirSeen > MirUpTo) then
    Exit;
  Why := '';
  Fn := nil;
  Body := TStringList.Create();
  try
    try
      Env := TAsmEnv.Create();
      Env.Module := AModule;
      Env.WantLines := MirDebugLines <> nil;
      Env.WantVars := MirFacts <> nil;
      Env.TrackLeaks := MirDebugMode;
      { a generic record's methods are the template's: the unit that
        declares it is the one a leak is reported under }
      if MirLeakUnit <> '' then
        Env.LeakUnit := MirLeakUnit
      else
        Env.LeakUnit := MirCurUnit;
      try
        Fn := LowerRoutine(ADecl, Env);
      finally
        Env.Free();
      end;
      Errs := TStringList.Create();
      MirVerifyFunction(Fn, Errs);
      if Errs.Count > 0 then
        Fail('the lowering of ' + ADecl.Name + ' produced invalid IR:' + LineEnding +
          Errs.Text + MirFunctionText(Fn));
      Errs.Free();
      MirDropDeadArc(Fn);
      { a debugger shows a variable from the routine's first line: the
        copy that gives it its first value stays }
      if Fn.DebugVars = nil then
        MirDropDeadCopies(Fn);
      if MirOpt and (Fn.DebugVars = nil) then
        MirOptimise(Fn);
      Target := AModule.Find(Fn.Name);
      if Target = nil then
        Why := 'no routine ' + Fn.Name + ' in the upstream assembly'
      else if ACPU <> cpuX86_64 then
        Why := 'no emitter for this CPU yet'
      else
      begin
        Unw := TUnwRoutine.Create();
        Marks := TStringList.Create();
        try
          if MirDebugLines <> nil then
            EmitX86_64(Fn, MirDone, Body, Unw, Marks)
          else
            EmitX86_64(Fn, MirDone, Body, Unw);
          AModule.ReplaceRoutine(Fn.Name, Body, Unw);
          for K := 0 to Marks.Count - 1 do
            MirDebugLines.Add(Fn.Name + '|' + Marks.Strings[K]);
          if MirFacts <> nil then
            TellVariables(TellDebugger(Fn.Name, Target, Marks), Fn, ADecl);
        finally
          Marks.Free();
        end;
        if EmitMir then
          WriteLn(MirFunctionText(Fn));
      end;
    except
      on E: EMirUnsupported do
        Why := E.Message;
      on E: EMirEmitUnsupported do
      begin
        Why := 'emitter: ' + E.Message;
        { what the emitter was given, for whoever asked to see the IR }
        if EmitMir then
          WriteLn(MirFunctionText(Fn));
      end;
      on E: ESpliceError do
        Why := E.Message;
    end;
  finally
    Body.Free();
    Fn.Free();
  end;
  Shown := ADecl.Name;
  if ADecl.OwnerTypeName <> '' then
    Shown := ADecl.OwnerTypeName + '.' + ADecl.Name;
  if Why = '' then
  begin
    Inc(MirDone);
    if MirReport then
      WriteLn(StdErr, 'mir   ', Shown);
    if MirSymbols then
      WriteLn(StdErr, 'sym   ', MirRoutineSymbol(ADecl));
  end
  else
  begin
    Inc(MirSkipped);
    if MirReport then
      WriteLn(StdErr, 'keep  ', Shown, ': ', Why);
  end;
end;

{ The methods of the instances of generic classes and records, and the
  instances of generic methods, that the semantic pass made for a unit or
  for the program. }
procedure MirInstances(AClasses, ARecords, AMethods: TObjectList; AModule: TAsmModule;
  ACPU: TTargetCPU);
var
  I, J: Int;
  Saved: string;
begin
  if AClasses <> nil then
    for I := 0 to AClasses.Count - 1 do
      if TGenericInstance(AClasses.Items[I]).TypeDesc is TRecordTypeDesc then
        MirCleanup(CodegenMangle(TGenericInstance(AClasses.Items[I]).TypeName),
          TRecordTypeDesc(TGenericInstance(AClasses.Items[I]).TypeDesc), AModule, ACPU, True);
  if AClasses <> nil then
    for I := 0 to AClasses.Count - 1 do
      if TGenericInstance(AClasses.Items[I]).ClassDef <> nil then
      begin
        { an instance's methods are the template's: they see what the unit
          that declares the template sees }
        Saved := MirCurUnit;
        if TGenericInstance(AClasses.Items[I]).DefUnitName <> '' then
          MirCurUnit := TGenericInstance(AClasses.Items[I]).DefUnitName;
        for J := 0 to TGenericInstance(AClasses.Items[I]).ClassDef.Methods.Count - 1 do
          MirRoutine(TMethodDecl(TGenericInstance(AClasses.Items[I]).ClassDef.Methods.Items[J]),
            AModule, ACPU, True);
        MirCurUnit := Saved;
      end;
  if ARecords <> nil then
    for I := 0 to ARecords.Count - 1 do
      if TGenericRecordInstance(ARecords.Items[I]).RecordDef <> nil then
      begin
        MirLeakUnit := TGenericRecordInstance(ARecords.Items[I]).DefUnitName;
        for J := 0 to TGenericRecordInstance(ARecords.Items[I]).RecordDef.Methods.Count - 1 do
          MirRoutine(TMethodDecl(TGenericRecordInstance(ARecords.Items[I]).RecordDef.Methods.Items[J]),
            AModule, ACPU, True);
        MirLeakUnit := '';
      end;
  if AMethods <> nil then
    for I := 0 to AMethods.Count - 1 do
      if TGenericMethodInstance(AMethods.Items[I]).MethodDecl <> nil then
        MirRoutine(TGenericMethodInstance(AMethods.Items[I]).MethodDecl, AModule, ACPU, True);
end;

{ AIntf, for a unit's implementation, is the unit's interface: a routine
  that is no method is bound only when the interface declares it.  ABare
  says the unit's symbols carry no unit name.  AMethods chooses what is
  walked: the methods of the block's types, or its other routines. }
procedure MirBlock(ABlock: TBlock; AModule: TAsmModule; ACPU: TTargetCPU; AIntf: TBlock;
  ABare, AMethods: Boolean);
var
  I, J: Int;
  Cls: TClassTypeDef;
  D: TMethodDecl;
  Shared: Boolean;
begin
  if ABlock = nil then
    Exit;
  if not AMethods then
  for I := 0 to ABlock.ProcDecls.Count - 1 do
  begin
    D := TMethodDecl(ABlock.ProcDecls.Items[I]);
    Shared := (AIntf = nil) or (D.OwnerTypeName <> '');
    if not Shared then
      for J := 0 to AIntf.ProcDecls.Count - 1 do
        if SameText(TMethodDecl(AIntf.ProcDecls.Items[J]).Name, D.Name) then
          Shared := True;
    MirRoutine(D, AModule, ACPU, Shared);
  end;
  { the methods of the classes the block declares }
  if AMethods then
  for I := 0 to ABlock.TypeDecls.Count - 1 do
    if TTypeDecl(ABlock.TypeDecls.Items[I]).Def is TClassTypeDef then
    begin
      Cls := TClassTypeDef(TTypeDecl(ABlock.TypeDecls.Items[I]).Def);
      if TTypeDecl(ABlock.TypeDecls.Items[I]).ResolvedDesc is TRecordTypeDesc then
        MirCleanup(CleanupStem(TTypeDesc(TTypeDecl(ABlock.TypeDecls.Items[I]).ResolvedDesc), AModule),
          TRecordTypeDesc(TTypeDecl(ABlock.TypeDecls.Items[I]).ResolvedDesc), AModule, ACPU, ABare);
      for J := 0 to Cls.Methods.Count - 1 do
        MirRoutine(TMethodDecl(Cls.Methods.Items[J]), AModule, ACPU, True);
    end
    else if TTypeDecl(ABlock.TypeDecls.Items[I]).Def is TRecordTypeDef then
      { and of the records }
      for J := 0 to TRecordTypeDef(TTypeDecl(ABlock.TypeDecls.Items[I]).Def).Methods.Count - 1 do
        MirRoutine(TMethodDecl(TRecordTypeDef(TTypeDecl(ABlock.TypeDecls.Items[I]).Def).Methods.Items[J]),
          AModule, ACPU, True);
end;

{ The routines of ABlock that another library provides. }
procedure MirImports(ABlock: TBlock; AModule: TAsmModule);
var
  I: Int;
  D: TMethodDecl;
  Sym: string;
begin
  if ABlock = nil then
    Exit;
  for I := 0 to ABlock.ProcDecls.Count - 1 do
  begin
    D := TMethodDecl(ABlock.ProcDecls.Items[I]);
    if (not D.IsExternal) or (D.ExternalLib = '') then
      Continue;
    if D.ExternalName <> '' then
      Sym := D.ExternalName
    else if D.ResolvedEmitName <> '' then
      Sym := CodegenMangle(D.ResolvedEmitName)
    else
      Sym := CodegenMangle(D.Name);
    AModule.AddImport(Sym, D.ExternalLib);
  end;
end;

{ Every routine of the program: those of each unit and of the program, of
  the instances of generic types, the sections, what thread variables and
  the static variables of generic instances need, and the cleanups of the
  two classes every program has, which have nothing to clean. }
{ The instances of generic routines that are no methods (Pick<T> made for
  Pick<Int>), each once in the module, after the unit's other routines as
  upstream writes them. }
procedure MirFuncInstances(AFuncs: TObjectList; ASeen: TStringList; AModule: TAsmModule;
  ACPU: TTargetCPU);
var
  I: Int;
  G: TGenericFuncInstance;
  Saved: string;
begin
  if AFuncs = nil then
    Exit;
  for I := 0 to AFuncs.Count - 1 do
  begin
    G := TGenericFuncInstance(AFuncs.Items[I]);
    if (G.MethodDecl = nil) or (ASeen.IndexOf(G.MethodDecl.Name) >= 0) then
      Continue;
    ASeen.Add(G.MethodDecl.Name);
    { the body is the template's: it sees what the unit declaring it sees }
    Saved := MirCurUnit;
    if G.DefUnitName <> '' then
      MirCurUnit := G.DefUnitName;
    MirLeakUnit := G.DefUnitName;
    MirRoutine(G.MethodDecl, AModule, ACPU, True);
    MirLeakUnit := '';
    MirCurUnit := Saved;
  end;
end;

procedure MirWalk(AProg: TProgram; AUnits: TObjectList; AModule: TAsmModule;
  const ATarget: TTargetDesc);
var
  I: Int;
  U: TUnit;
  Later: TObjectList;
  Seen: TStringList;
begin
  Seen := TStringList.Create();
  if MirOwn then
    MirLater := TObjectList.Create(True);
  if AUnits <> nil then
    for I := 0 to AUnits.Count - 1 do
    begin
      U := TUnit(AUnits.Items[I]);
      if not UnitIsOurs(U.Name) then
        Continue;
      MirCurUnit := U.Name;
      MirCurSource := U.SourceFile;
      { in upstream's order: methods, the instances of generic types,
        then the routines that are no methods }
      MirBlock(U.IntfBlock, AModule, ATarget.CPU, nil, IsUnmangledUnit(U.Name), True);
      MirInstances(U.GenericInstances, U.GenericRecordInstances, U.GenericMethodInstances,
        AModule, ATarget.CPU);
      MirBlock(U.ImplBlock, AModule, ATarget.CPU, U.IntfBlock, IsUnmangledUnit(U.Name), True);
      MirBlock(U.IntfBlock, AModule, ATarget.CPU, nil, IsUnmangledUnit(U.Name), False);
      MirBlock(U.ImplBlock, AModule, ATarget.CPU, U.IntfBlock, IsUnmangledUnit(U.Name), False);
      MirFuncInstances(U.GenericFuncInstances, Seen, AModule, ATarget.CPU);
    end;
  if MirRootUnit = '' then
  begin
    MirCurUnit := AProg.Name;
    MirCurSource := '';
    MirBlock(AProg.Block, AModule, ATarget.CPU, nil, False, True);
    MirInstances(AProg.GenericInstances, AProg.GenericRecordInstances,
      AProg.GenericMethodInstances, AModule, ATarget.CPU);
    MirBlock(AProg.Block, AModule, ATarget.CPU, nil, False, False);
    MirFuncInstances(AProg.GenericFuncInstances, Seen, AModule, ATarget.CPU);
  end;
  Seen.Free();
  MirSections(AProg, AUnits, AModule, ATarget);
  if MirLater <> nil then
  begin
    { the cleanups that waited }
    Later := MirLater;
    MirLater := nil;
    for I := 0 to Later.Count - 1 do
    begin
      MirCurUnit := TLaterCleanup(Later.Items[I]).InUnit;
      MirCleanup(TLaterCleanup(Later.Items[I]).Stem, TLaterCleanup(Later.Items[I]).Desc,
        AModule, ATarget.CPU, TLaterCleanup(Later.Items[I]).Weak);
    end;
    Later.Free();
  end;
  if AUnits <> nil then
    for I := 0 to AUnits.Count - 1 do
    begin
      U := TUnit(AUnits.Items[I]);
      if not UnitIsOurs(U.Name) then
        Continue;
      MirThreadFinis(U.IntfBlock, U.Name, AModule, ATarget.CPU);
      MirThreadFinis(U.ImplBlock, U.Name, AModule, ATarget.CPU);
    end;
  if MirRootUnit = '' then
    MirThreadFinis(AProg.Block, '', AModule, ATarget.CPU);
  if AUnits <> nil then
    for I := 0 to AUnits.Count - 1 do
      if UnitIsOurs(TUnit(AUnits.Items[I]).Name) then
        MirStaticReleases(TUnit(AUnits.Items[I]).GenericInstances,
          TUnit(AUnits.Items[I]).GenericRecordInstances, AModule, ATarget.CPU);
  if MirRootUnit <> '' then
    Exit;
  MirStaticReleases(AProg.GenericInstances, AProg.GenericRecordInstances, AModule, ATarget.CPU);
  { the two classes every program has are the program's to write }
  MirCleanup('TObject', nil, AModule, ATarget.CPU, False);
  MirCleanup('TCustomAttribute', nil, AModule, ATarget.CPU, False);
end;

var
  SourceFile, OutputFile: string;
  EmitAsm, ListRoutines: Boolean;
  SearchPaths, Defines, ConfigPaths: TStringList;
  ReplaceNames, ReplaceFiles: TStringList;
  Opts: TBackendOpts;
  Driver: TBackendDriver;
  Source, Body, Extra: TStringList;
  Lexer: TLexer;
  Parser: TParser;
  Prog: TProgram;
  Semantic: TSemanticAnalyser;
  Loader: TUnitLoader;
  Units, UnitIfaces, PhaseStubs: TObjectList;
  CG: ICodeGen;
  Module: TAsmModule;
  AsmText, AsmFile, Err, Arg, CfgRtlSrc, CfgRtlCache, SrcDir, RTLSrc, DebugText: string;
  I, J, K, Eq, InTable: Int;
  Rec: string;
  DL: TDbgLine;
  Facts: TDbgFacts;
  OE: TOPDFEmitter;
begin
  if ((ParamCount() = 2) or (ParamCount() = 3)) and (ParamStr(1) = '--mir-assemble') then
  begin
    { a text on its own: assembled here and by upstream, the two compared;
      with a second name the object is written there }
    if not FileExists(ParamStr(2)) then
      Fail('file not found: ' + ParamStr(2));
    CheckAssembler(ReadFile(ParamStr(2)), ParamStr(2));
    if ParamCount() = 3 then
      WriteObject(ReadFile(ParamStr(2)), ParamStr(3));
    Halt(0);
  end;
  if (ParamCount() >= 3) and (ParamStr(1) = '--mir-link') then
  begin
    { --mir-link <program> <object>...: objects on their own }
    LinkFiles();
    Halt(0);
  end;
  if (ParamCount() > 0) and (ParamStr(1) = '--backend') then
    DelegateToUpstream();
  MirCheckLink := False;
  MirRootUnit := '';
  MirEnabled := False;
  MirMakes := True;
  { BLAISE_MIR_OPT=1 is --mir-opt on every command line: it runs the checks
    written for the plain build over the optimised one }
  if GetEnvironmentVariable('BLAISE_MIR_OPT') = '1' then
    MirOpt := True;
  EmitMir := False;
  MirReport := False;
  MirSymbols := False;
  MirOnly := '';
  MirDebugLines := nil;
  MirFacts := nil;
  MirFactSeq := 0;
  MirCurSource := '';
  MirFrom := 0;
  MirUpTo := 1000000000;
  MirSeen := 0;
  MirDone := 0;
  MirSkipped := 0;
  MirHandAsm := 0;
  MirMade := 0;
  MirMadeKept := 0;
  SourceFile := '';
  OutputFile := '';
  EmitAsm := False;
  ListRoutines := False;
  SearchPaths := TStringList.Create();
  Defines := TStringList.Create();
  ReplaceNames := TStringList.Create();
  ReplaceFiles := TStringList.Create();
  Opts := TBackendOpts.Create();
  Opts.Target := HostTarget();
  Opts.LinkLibs := TStringList.Create();
  Opts.UserLinkLibs := TStringList.Create();

  I := 1;
  while I <= ParamCount() do
  begin
    Arg := ParamStr(I);
    if (Arg = '--source') and (I < ParamCount()) then
    begin
      Inc(I);
      SourceFile := ParamStr(I);
    end
    else if (Arg = '--output') and (I < ParamCount()) then
    begin
      Inc(I);
      OutputFile := ParamStr(I);
    end
    else if (Arg = '--unit-path') and (I < ParamCount()) then
    begin
      Inc(I);
      SearchPaths.Add(ParamStr(I));
    end
    else if Arg = '--static' then
      Opts.LinkMode := lmStatic
    else if Arg = '--dynamic' then
      Opts.LinkMode := lmDynamic
    else if Arg = '--debug' then
      Opts.DebugMode := True
    else if ((Arg = '--lib-path') or (Arg = '-Fl')) and (I < ParamCount()) then
    begin
      Inc(I);
      if Opts.LibPaths = nil then
        Opts.LibPaths := TStringList.Create();
      Opts.LibPaths.Add(ParamStr(I));
    end
    else if (Arg = '--rtl-src') and (I < ParamCount()) then
    begin
      Inc(I);
      Opts.RTLSrcDir := ParamStr(I);
    end
    else if (Arg = '--replace') and (I < ParamCount()) then
    begin
      { --replace Routine=body.s : splice a hand-written body in. }
      Inc(I);
      Eq := Pos('=', ParamStr(I));
      if Eq < 0 then
        Fail('--replace takes Routine=file');
      ReplaceNames.Add(Copy(ParamStr(I), 0, Eq));
      ReplaceFiles.Add(Copy(ParamStr(I), Eq + 1, Length(ParamStr(I))));
    end
    else if Arg = '--mir' then
      MirEnabled := True
    else if Arg = '--emit-mir' then
    begin
      MirEnabled := True;
      EmitMir := True;
    end
    else if Arg = '--mir-report' then
    begin
      MirEnabled := True;
      MirReport := True;
    end
    else if Arg = '--mir-own' then
    begin
      MirEnabled := True;
      MirOwn := True;
    end
    else if Arg = '--mir-unit' then
    begin
      { the source is a unit: its object is written, nothing is linked }
      MirEnabled := True;
      MirOwn := True;
      MirRootUnit := '?';
    end
    else if Arg = '--mir-check-asm' then
      MirCheckAsm := True
    else if Arg = '--mir-check-link' then
      MirCheckLink := True
    else if Arg = '--mir-data' then
    begin
      MirEnabled := True;
      MirReport := True;
      MirDataShow := True;
    end
    else if Arg = '--mir-no-made' then
      { the routines a backend makes up stay upstream's: for finding a fault }
      MirMakes := False
    else if Arg = '--mir-opt' then
      { the passes that make the code smaller and faster }
      MirOpt := True
    else if Arg = '--mir-no-registers' then
      { every value in the frame: for finding a fault in the promotion }
      MirHomesPromote := False
    else if Arg = '--mir-symbols' then
    begin
      { the label of every routine the IR wrote, for tools that watch them }
      MirEnabled := True;
      MirSymbols := True;
    end
    else if Arg = '--debug-opdf' then
    begin
      Opts.OPDFEnabled := True;
      MirDebugLines := TStringList.Create();
    end
    else if (Arg = '--mir-range') and (I + 1 < ParamCount()) then
    begin
      { to find the routine behind a difference: only routines FROM+1 to
        UPTO, in the order the program is walked, go through the IR }
      MirEnabled := True;
      MirFrom := StrToInt(ParamStr(I + 1));
      MirUpTo := StrToInt(ParamStr(I + 2));
      I := I + 2;
    end
    else if (Arg = '--mir-only') and (I < ParamCount()) then
    begin
      Inc(I);
      MirEnabled := True;
      MirOnly := ParamStr(I);
    end
    else if Arg = '--emit-asm' then
      EmitAsm := True
    else if Arg = '--list-routines' then
      ListRoutines := True
    else
      Fail('unknown option ' + Arg);
    Inc(I);
  end;
  if SourceFile = '' then
    Fail('--source is required');
  if (OutputFile = '') and (not EmitAsm) and (not ListRoutines) and (not EmitMir)
     and (not MirReport) then
    Fail('--output is required (or --emit-asm / --emit-mir / --mir-report / --list-routines)');
  if not FileExists(SourceFile) then
    Fail('source file not found: ' + SourceFile);

  AddTargetDefines(Opts.Target, Defines);
  SetActiveDefines(Defines);

  ConfigPaths := TStringList.Create();
  CfgRtlSrc := Opts.RTLSrcDir;
  CfgRtlCache := Opts.RTLCacheDir;
  LoadConfigPaths(ConfigPaths, CfgRtlSrc, CfgRtlCache);
  if Opts.RTLSrcDir = '' then
    Opts.RTLSrcDir := CfgRtlSrc;
  if Opts.RTLCacheDir = '' then
    Opts.RTLCacheDir := CfgRtlCache;
  for I := 0 to ConfigPaths.Count - 1 do
    SearchPaths.Add(ConfigPaths.Strings[I]);
  ConfigPaths.Free();

  SrcDir := ExtractFilePath(ExpandFileName(SourceFile));
  if (SrcDir <> '') and DirectoryExists(SrcDir) then
    AddOnce(SearchPaths, SrcDir);
  RTLSrc := Opts.RTLSrcDir;
  if RTLSrc = '' then
    RTLSrc := GetEnvironmentVariable('BLAISE_RTL_SRC');
  if RTLSrc = '' then
    RTLSrc := RTLSourceDir();
  { without the ".." a path beside the executable carries: the path is
    what a debugger is told for the runtime's lines }
  if RTLSrc <> '' then
    RTLSrc := ExpandFileName(RTLSrc);
  if (RTLSrc <> '') and DirectoryExists(RTLSrc) then
    AddOnce(SearchPaths, RTLSrc);
  SetUnitSearchPaths(SearchPaths);

  Driver := GetDriver(bkNative);
  Err := Driver.ValidateOptions(Opts);
  if Err <> '' then
    Fail(Err);
  if OutputFile <> '' then
  begin
    Err := Driver.CheckToolchain(Opts);
    if Err <> '' then
      Fail(Err);
  end;

  Source := TStringList.Create();
  if MirRootUnit <> '' then
  begin
    { the unit is reached as the one unit of a program that does nothing:
      the analysis is the one a program's units get, and only what is the
      unit's own is written }
    MirRootUnit := ChangeFileExt(ExtractFileName(SourceFile), '');
    Source.Text := 'program mir_unit_root;' + LineEnding + 'uses ' + MirRootUnit + ';' +
      LineEnding + 'begin' + LineEnding + 'end.' + LineEnding;
  end
  else
    Source.LoadFromFile(SourceFile);
  Units := nil;
  Loader := nil;
  UnitIfaces := TObjectList.Create(True);
  AsmText := '';
  try
    Lexer := TLexer.Create(Source.Text, SourceFile);
    Lexer.ApplyDefines(Defines);
    Parser := TParser.Create(Lexer);
    if Parser.IsUnitTopLevel() then
      Fail('a unit as the top source is not handled yet');
    Prog := Parser.Parse();

    Semantic := TSemanticAnalyser.Create();
    if Prog.UsedUnits.Count > 0 then
    begin
      Loader := TUnitLoader.Create(SearchPaths, Defines);
      Units := Loader.LoadAll(Prog.UsedUnits);
      if Loader.PrebuiltIfaces.Count > 0 then
        Fail('prebuilt unit objects on the search path are not handled yet');
      if not OrderValid(Units) then
      begin
        { the stubs live as long as the analyser, which keeps references }
        PhaseStubs := TObjectList.Create(True);
        AnalyseUnitsInPhases(Semantic, Units, UnitIfaces, PhaseStubs);
      end
      else
      for I := 0 to Units.Count - 1 do
      begin
        Semantic.AnalyseUnitForExport(TUnit(Units.Items[I]));
        UnitIfaces.Add(ExportUnitInterface(TUnit(Units.Items[I]), UnitIfaces,
          Semantic.GetSymbolTable()));
        RecordGenericDepNames(TUnitInterface(UnitIfaces.Items[UnitIfaces.Count - 1]),
          Semantic.GenericSourceUnits());
        Semantic.RegisterUnitIface(TUnitInterface(UnitIfaces.Items[UnitIfaces.Count - 1]));
      end;
    end;
    Semantic.XrefSource := ExpandFileName(SourceFile);
    Semantic.Analyse(Prog);

    AsmText := '';
    if not MirOwn then
    begin
      CG := Driver.CreateCodeGen(Opts);
      CG.SetSymbolTable(Prog.SymbolTable);
      if (Units <> nil) and (Units.Count > 0) then
      begin
        for I := 0 to Units.Count - 1 do
          CG.AppendUnit(TUnit(Units.Items[I]));
        CG.AppendProgram(Prog);
      end
      else
        CG.Generate(Prog);
      AsmText := CG.GetOutput();
    end;

    CollectLinkLibs(Opts, Prog.LinkLibs, True);
    if Units <> nil then
      for I := 0 to Units.Count - 1 do
        CollectLinkLibs(Opts, TUnit(Units.Items[I]).LinkLibs,
          not IsRTLOwnedUnit(TUnit(Units.Items[I]).Name));
  except
    on E: Exception do
      Fail(Exception(E).ClassName + ': ' + Exception(E).Message);
  end;

  { a build for a debugger is not optimised, in any mode }
  if Opts.OPDFEnabled then
    MirOpt := False;
  if MirOwn then
  begin
    if Opts.Target.CPU <> cpuX86_64 then
      Fail('--mir-own: only x86-64 so far');
    if Opts.OPDFEnabled then
    begin
      { as upstream does for a debugger: every variable in the frame }
      MirFacts := TDbgFacts.Create();
      MirHomesPromote := False;
    end;
    Module := TAsmModule.CreateOwn(not GNoUnwindTables);
  end
  else
    Module := TAsmModule.Create(AsmText);
  if MirEnabled then
  begin
    MirUnitNames := TStringList.Create();
    MirWalked := TStringList.Create();
    MirWalked.Sorted := True;
    MirElemTypes := TObjectList.Create(False);
    MirOwnHooks := MirMakes and (MirOnly = '') and (Opts.Target.CPU = cpuX86_64);
    MirProgramName := Prog.Name;
    MirDebugMode := Opts.DebugMode;
    MirProgSym := Prog.SymbolTable;
    { Code is being written, and the symbol table is told so, as upstream's
      backend tells it and leaves it told: from then on a lookup finds the
      classes of a unit's implementation too.  When upstream's backend has
      run before this (the hybrid mode) it is already so. }
    if MirProgSym <> nil then
      MirProgSym.InCodegen := True;
    if Opts.Target.CPU = cpuX86_64 then
    begin
      MirData := TDataWriter.Create(Prog.Name, Prog.SymbolTable);
      MirPool := TUpstreamStrings.Create();
      MirPool.Module := Module;
      MirPool.Own := MirOwn;
      MirData.Strings := MirPool;
      MirRootLo := 0;
      try
        if MirRootUnit <> '' then
        begin
          { the other units' data is laid out only so that its labels are
            known: it is theirs to write, and so are TObject's tables, which
            the program writes }
          MirData.SkipSystem();
          for I := 0 to Units.Count - 1 do
          begin
            MirPool.Sink := not UnitIsOurs(TUnit(Units.Items[I]).Name);
            if not MirPool.Sink then
              MirRootLo := MirData.Count();
            MirData.AddUnit(TUnit(Units.Items[I]));
          end;
          MirPool.Sink := False;
        end
        else
        begin
          if Units <> nil then
            for I := 0 to Units.Count - 1 do
              MirData.AddUnit(TUnit(Units.Items[I]));
          MirData.AddProgram(Prog);
        end;
      except
        on E: Exception do
        begin
          MirDataFault := Exception(E).Message;
          MirData := nil;
        end;
      end;
    end;
    if MirOwn then
    begin
      if MirData = nil then
        Fail('--mir-own: the data could not be written: ' + MirDataFault);
      for I := 0 to MirData.Count() - 1 do
        Module.DeclareLabel(MirData.Block(I).Name,
          (MirData.Block(I).Section = 'tbss') or (MirData.Block(I).Section = 'tdata'));
    end;
    MirLabelSeen := TStringList.Create();
    MirOwnVars := TStringList.Create();
    MirOwnVars.Sorted := True;
    MirWeakVars := TStringList.Create();
    MirClash := TStringList.Create();
    if Units <> nil then
      for I := 0 to Units.Count - 1 do
      begin
        NoteVars(TUnit(Units.Items[I]).IntfBlock, TUnit(Units.Items[I]).Name);
        NoteVars(TUnit(Units.Items[I]).ImplBlock, TUnit(Units.Items[I]).Name);
      end;
    NoteVars(Prog.Block, Prog.Name);
    for I := 0 to Prog.Block.Decls.Count - 1 do
      for J := 0 to TVarDecl(Prog.Block.Decls.Items[I]).Names.Count - 1 do
        for K := 0 to Prog.Block.ProcDecls.Count - 1 do
          if (TMethodDecl(Prog.Block.ProcDecls.Items[K]).OwnerTypeName = '') and
             SameText(TMethodDecl(Prog.Block.ProcDecls.Items[K]).Name,
               TVarDecl(Prog.Block.Decls.Items[I]).Names.Strings[J]) and
             (MirClash.IndexOf(TVarDecl(Prog.Block.Decls.Items[I]).Names.Strings[J]) < 0) then
            MirClash.Add(TVarDecl(Prog.Block.Decls.Items[I]).Names.Strings[J]);
    if Units <> nil then
      for I := 0 to Units.Count - 1 do
        MirUnitNames.Add(TUnit(Units.Items[I]).Name);
    if MirOwn then
    begin
      { the routines are declared, with nothing lowered, so that a body can
        name a routine that comes after it; then they get their bodies }
      MirDeclaring := True;
      MirWalk(Prog, Units, Module, Opts.Target);
      MirDeclaring := False;
      MirWalked.Clear();
      MirLabelSame := 0;
      MirLabelDiff := 0;
    end;
    MirWalk(Prog, Units, Module, Opts.Target);
    { the routines the lowering asked for, for the elements of the arrays
      it resizes: made last, since any routine may ask.  Making one asks
      for nothing. }
    for I := 0 to MirElemTypes.Count - 1 do
      MirInstall(SynthElemHook('__MirElems_' + IntToStr(I), TTypeDesc(MirElemTypes.Items[I])),
        Module, Opts.Target.CPU, True);
    if MirOwn then
    begin
      for I := MirRootLo to MirData.Count() - 1 do
        Module.AddData(MirData.Block(I).Section, MirData.Block(I).Lines);
      if Units <> nil then
        for I := 0 to Units.Count - 1 do
          if UnitIsOurs(TUnit(Units.Items[I]).Name) then
          begin
            MirImports(TUnit(Units.Items[I]).IntfBlock, Module);
            MirImports(TUnit(Units.Items[I]).ImplBlock, Module);
          end;
      if MirRootUnit = '' then
        MirImports(Prog.Block, Module);
      if Module.Unfinished() <> '' then
        Fail('--mir-own: routines left without a body:' + Module.Unfinished());
    end;
    if MirReport then
    begin
      { what the assembly holds that the walk never met: the count above is
        of the routines met, and this says what it leaves out }
      J := 0;
      K := 0;
      for I := 0 to Module.RoutineCount() - 1 do
        if (not Module.Routine(I).Replaced) and
           (MirWalked.IndexOf(Module.Routine(I).Name) < 0) then
        begin
          Rec := Module.Routine(I).Name;
          if (Copy(Rec, 0, 14) = '_FieldCleanup_') or (Copy(Rec, 0, 11) = '__DynElems_') or
             (Copy(Rec, 0, 5) = 'itab_') or (Rec = 'main') then
          begin
            Inc(K);
            WriteLn(StdErr, 'upstr ', Rec);
          end
          else
          begin
            Inc(J);
            WriteLn(StdErr, 'unmet ', Rec);
          end;
        end;
      WriteLn(StdErr, Module.RoutineCount(), ' routine(s) in the assembly: ', K + MirMadeKept,
        ' made by the backend and left, ', MirMade, ' made here, ', MirHandAsm, ' written in assembly, ', J,
        ' others the walk did not meet');
      WriteLn(StdErr, MirDone, ' routine(s) through the IR, ', MirSkipped, ' kept from upstream');
      WriteLn(StdErr, MirHeadSame, ' routine(s) bound as upstream binds them, ', MirHeadDiff,
        ' bound another way, ', MirExtra, ' expected that the assembly lacks');
      WriteLn(StdErr, MirLabelSame, ' variable label(s) the rule gives as the assembly does, ',
        MirLabelDiff, ' otherwise');
      WriteLn(StdErr, MirAsmSame, ' routine(s) written in assembly copied as upstream copies them, ',
        MirAsmDiff, ' otherwise');
      if Opts.Target.CPU = cpuX86_64 then
        MirDataCheck(Module);
    end;
  end;
  try
    for I := 0 to ReplaceNames.Count - 1 do
    begin
      Body := TStringList.Create();
      Body.LoadFromFile(ReplaceFiles.Strings[I]);
      Module.ReplaceBody(ReplaceNames.Strings[I], Body);
      Body.Free();
    end;
  except
    on E: Exception do
      Fail(Exception(E).Message);
  end;

  if ListRoutines then
  begin
    InTable := 0;
    for I := 0 to Module.RoutineCount() - 1 do
    begin
      if Module.Routine(I).InUnwindTable then
      begin
        Inc(InTable);
        WriteLn('unwind  ', Module.Routine(I).Name);
      end
      else
        WriteLn('free    ', Module.Routine(I).Name);
    end;
    WriteLn(StdErr, Module.RoutineCount(), ' routines, ', InTable,
      ' with managed slots in the unwind table');
  end;
  DebugText := '';
  if Opts.OPDFEnabled and (not MirOwn) and (CG.GetDebugFacts() <> nil) then
  begin
    { Upstream's debug facts describe the bodies upstream wrote.  For a
      routine the IR replaced, the statement labels are gone and the frame
      is laid out differently.  Its lines become the IR's own markers; its
      variables are dropped rather than left pointing at the wrong places
      of the frame. }
    Facts := CG.GetDebugFacts();
    for I := 0 to Module.RoutineCount() - 1 do
      if Module.Routine(I).Replaced then
        for J := 0 to Facts.Funcs.Count - 1 do
          if TDbgFunc(Facts.Funcs.Items[J]).SymbolName = Module.Routine(I).Name then
          begin
            TDbgFunc(Facts.Funcs.Items[J]).Lines.Clear();
            TDbgFunc(Facts.Funcs.Items[J]).Vars.Clear();
            for K := 0 to MirDebugLines.Count - 1 do
            begin
              Rec := MirDebugLines.Strings[K];
              if Copy(Rec, 0, Length(Module.Routine(I).Name) + 1) <> Module.Routine(I).Name + '|' then
                Continue;
              Rec := Copy(Rec, Length(Module.Routine(I).Name) + 1, Length(Rec));
              DL := TDbgLine.Create();
              DL.LabelName := Copy(Rec, 0, Pos('=', Rec));
              DL.Line := StrToInt(Copy(Rec, Pos('=', Rec) + 1, Length(Rec))) mod MIR_LINE_COLUMN;
              DL.Col := StrToInt(Copy(Rec, Pos('=', Rec) + 1, Length(Rec))) div MIR_LINE_COLUMN;
              TDbgFunc(Facts.Funcs.Items[J]).Lines.Add(DL);
            end;
          end;
    OE := TOPDFEmitter.Create(Prog, SourceFile);
    try
      OE.SetFacts(Facts);
      DebugText := OE.GetOutput();
    finally
      OE.Free();
    end;
  end;
  if MirFacts <> nil then
  begin
    { upstream's writer of the debugger's section walks the declarations
      for types, globals and constants; the routines it takes from here }
    OE := TOPDFEmitter.Create(Prog, SourceFile);
    try
      OE.SetFacts(MirFacts);
      DebugText := OE.GetOutput();
    finally
      OE.Free();
    end;
  end;
  AsmText := Module.Text();
  if DebugText <> '' then
    AsmText := AsmText + LineEnding + DebugText;
  Module.Free();

  if EmitAsm then
    Write(AsmText);
  if MirCheckAsm then
    CheckAssembler(AsmText, OutputFile);
  if MirRootUnit <> '' then
  begin
    if OutputFile <> '' then
      try
        WriteObject(AsmText, OutputFile);
      except
        on E: Exception do
          Fail('assembler: ' + E.Message);
      end;
    Halt(0);
  end;
  if (OutputFile <> '') and MirOwn and LinkHere(AsmText, OutputFile, Opts, MirCheckLink) then
    Halt(0);
  if MirCheckLink then
    WriteLn(StdErr, 'link: left to upstream''s linker (the program does not stand on its own)');
  if OutputFile <> '' then
  begin
    AsmFile := ChangeFileExt(OutputFile, Driver.IRFileExt());
    Source.Text := AsmText;
    Source.SaveToFile(AsmFile);
    Extra := TStringList.Create();
    Err := Driver.LinkProgram(AsmFile, OutputFile, Opts, Extra);
    Extra.Free();
    DeleteFile(AsmFile);
    if Err <> '' then
      Fail(Err);
  end;
end.
