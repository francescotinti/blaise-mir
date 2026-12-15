{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
program BlaiseMir;

{ Stage-0 driver.  Runs the upstream front-end and native backend through
  their public units, exposes the generated assembly to mir.splice, then
  hands the text to the upstream assembler and linker.

  It follows the whole-program path of upstream's Blaise.pas (the one
  --no-incremental takes): every unit is analysed and generated into one
  assembly text.  Not handled yet, and reported as such: a unit as the top
  source, prebuilt unit objects on the search path, and an
  implementation-use cycle between units. }

uses
  SysUtils, Classes, contnrs,
  uLexer, uParser, uAST, uSymbolTable, uSemantic,
  blaise.codegen, blaise.codegen.target, blaise.codegen.driver,
  blaise.codegen.native.driver,
  uUnitLoader, uUnitInterface, uUnitInterfaceIO, uSemanticExport,
  uConfig, uToolchain,
  mir.splice;

procedure Fail(const AMsg: string);
begin
  WriteLn(StdErr, 'blaise-mir: ', AMsg);
  Halt(1);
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

{ A library bound by a runtime.* or rtl.* unit does not count as a user
  library: the freestanding kernel leaf replaces it, so it must not force a
  dynamic link (upstream Blaise.pas, IsRTLOwnedUnit). }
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
  Units, UnitIfaces: TObjectList;
  CG: ICodeGen;
  Module: TAsmModule;
  AsmText, AsmFile, Err, Arg, CfgRtlSrc, CfgRtlCache, SrcDir, RTLSrc: string;
  I, Eq, InTable: Int;
begin
  if (ParamCount() > 0) and (ParamStr(1) = '--backend') then
    DelegateToUpstream();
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
  if (OutputFile = '') and (not EmitAsm) and (not ListRoutines) then
    Fail('--output is required (or --emit-asm / --list-routines)');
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
        Fail('an implementation-use cycle between units is not handled yet');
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

    CollectLinkLibs(Opts, Prog.LinkLibs, True);
    if Units <> nil then
      for I := 0 to Units.Count - 1 do
        CollectLinkLibs(Opts, TUnit(Units.Items[I]).LinkLibs,
          not IsRTLOwnedUnit(TUnit(Units.Items[I]).Name));
  except
    on E: Exception do
      Fail(Exception(E).ClassName + ': ' + Exception(E).Message);
  end;

  { The IR pipeline will plug in here: lower the routines it covers, emit
    their bodies, and splice them over the upstream ones. }
  Module := TAsmModule.Create(AsmText);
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
  AsmText := Module.Text();
  Module.Free();

  if EmitAsm then
    Write(AsmText);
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
