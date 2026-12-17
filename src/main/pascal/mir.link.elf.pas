{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.link.elf;

(* The linker for a program that stands on its own: relocatable objects
  (the module's and the runtime's) to an ELF executable at a fixed address,
  with no dynamic loader and no C library.

  The image is the one upstream's linker writes (blaise.linker.elf, static
  mode), so that the two can be compared byte for byte:

      the file header and the program headers
      the code and the read-only data          one loadable run
      the written data, the thread image,
      the zero-filled data                     a second run, on a new page
      the symbol table and its names           for tools, not loaded
      the section headers

  Sections of the same name are joined in the order the objects come.  A
  global symbol is the first strong definition, or the first weak one when
  there is no strong one.  A program that needs a symbol none of the objects
  defines cannot stand on its own: Unresolved names them, and the caller
  links it against the C library instead.

  That second kind of program (SetDynamic) is laid out from address zero, to
  be loaded anywhere, and names the loader that finishes it:

      the headers, the loader's name, the tables the loader reads
        (.hash, .dynsym, .dynstr, .rela.dyn, .rela.plt), read-only data
      the code, and a stub for every routine of a library (.plt)
      what is written once and then protected: .init_array, .dynamic, .got
      the written data, the thread image, the zero-filled data

  Every symbol no object defines is taken to be a routine of a library and
  reached through its stub; every address stored in data is listed for the
  loader to move with the program. *)

interface

uses
  SysUtils, Classes, Generics.Collections, streams, mir.obj;

type
  EMirLink = class(Exception);

  TInSection = record
    Name: string;
    Typ: Int;
    Flags: Int64;
    At: Int64;          { in the file }
    Size: Int64;
    Info: Int;
    Link: Int;
    Align: Int64;
    Merged: Int;        { the output section it joined, -1 when left out }
    Offset: Int64;      { where in that section }
  end;

  TInSymbol = record
    Name: string;
    Value: Int64;
    Size: Int64;
    Bind: Int;
    Typ: Int;
    Shndx: Int;
  end;

  TInReloc = record
    Target: Int;
    Offset: Int64;
    Sym: Int;
    Typ: Int;
    Addend: Int64;
  end;

  { a relocatable object, read }
  TInObject = class
  public
    Name: string;
    Bytes: string;
    Secs: array of TInSection;
    SecCount: Int;
    Syms: array of TInSymbol;
    SymCount: Int;
    Rels: array of TInReloc;
    RelCount: Int;
    constructor Create(const AName, ABytes: string);
    destructor Destroy; override;
  end;

  TOutSection = class
  public
    Name: string;
    Typ: Int;
    Flags: Int64;
    Align: Int64;
    Data: TObjBytes;
    Size: Int64;
    Addr: Int64;        { -1 until placed; a section that is not loaded stays so }
    Number: Int;        { its section header, 0 until placed }
    constructor Create;
    destructor Destroy; override;
  end;

  TMirLinker = class
  private
    FObjects: TList<TInObject>;
    FOut: TList<TOutSection>;
    FByName: TDictionary<string, Int>;
    FPlaced: TList<TOutSection>;
    FGlobal: TDictionary<string, Int>;
    FGAddr: array of Int64;
    FGWeak: array of Boolean;
    FGCount: Int;
    FBase, FPage: Int64;
    FTlsAddr, FTlsSize, FTlsAlign, FTlsFile: Int64;
    FDynamic: Boolean;
    FNeeded: TStringList;               { the libraries beside the C library }
    FPltNames: TStringList;             { the routines reached through a stub }
    FPltIndex: TDictionary<string, Int>;
    FDynNames: TStringList;             { .dynsym's names, the empty one first }
    FInterp, FHash, FDynSym, FDynStr, FRelaDyn, FRelaPlt, FPlt, FDynData, FGot,
      FNeededDyn: TObjBytes;
    FInterpAddr, FHashAddr, FDynSymAddr, FDynStrAddr, FRelaDynAddr, FRelaPltAddr,
      FPltAddr, FDynAddr, FGotAddr, FInitAddr, FInitSize, FFiniAddr, FFiniSize: Int64;
    FRelAt, FRelVal: array of Int64;    { the addresses the loader moves }
    FRelCount: Int;
    FAbsCount: Int;                     { 64-bit address relocations in all objects }
    function DynStr(const S: string): Int;
    procedure PlaceThread(var AAddr: Int64);
    procedure Externals();
    procedure DynTables();
    procedure LayoutDyn();
    procedure DynamicSection();
    function DynImage(AEntry: Int64): string;
    function Wanted(const ASec: TInSection): Boolean;
    procedure Merge(AObj: TInObject);
    procedure Place(AOut: TOutSection; var AAddr: Int64);
    procedure Layout();
    function BaseOf(AObj: TInObject; AShndx: Int): Int64;
    procedure Globals();
    procedure Synth(const AName: string; AAddr: Int64);
    procedure Synthesized();
    function IsSynth(const AName: string): Boolean;
    function AddrOf(AObj: TInObject; ASym: Int): Int64;
    procedure Relocate();
    function SymbolTable(ATab, ANames: TObjBytes): Int;
    function Image(AEntry: Int64): string;
  public
    constructor Create;
    destructor Destroy; override;
    { the linker owns the object }
    procedure Add(AObj: TInObject);
    procedure AddFile(const APath: string);
    { the strong symbols no object defines, each once; how many }
    function Unresolved(ANames: TStringList): Int;
    { a program finished by the loader, against the C library }
    procedure SetDynamic(AOn: Boolean);
    { one more library the loader is to bring, by the name it goes by }
    procedure NeedLibrary(const ASoname: string);
    function Link(const AEntry: string): string;
  end;

{ a file's bytes }
function MirReadBytes(const APath: string): string;
{ the bytes as a file that can be run }
procedure MirWriteProgram(const APath, ABytes: string);

implementation

function _MakeExecutable(const APath: string): Int32;
  external name '_MakeExecutable';

const
  SHT_PROGBITS = 1;
  SHT_SYMTAB = 2;
  SHT_STRTAB = 3;
  SHT_RELA = 4;
  SHT_NOBITS = 8;
  SHF_WRITE = 1;
  SHF_ALLOC = 2;
  SHF_EXEC = 4;
  SHF_TLS = $400;
  STB_LOCAL = 0;
  STB_GLOBAL = 1;
  STB_WEAK = 2;
  SHN_ABS = $FFF1;
  SHN_COMMON = $FFF2;
  KEY_SHIFT = 44;
  DYN_ENTRIES = 32;        { room kept for .dynamic }
  DYN_HEADERS = 11;        { program headers of a program the loader finishes }
  C_LIBRARY = 'libc.so.6';
  LOADER = '/lib64/ld-linux-x86-64.so.2';

function ElfHash(const S: string): Int64;
var
  H, G: Int64;
  I: Int;
begin
  H := 0;
  for I := 0 to Length(S) - 1 do
  begin
    H := ((H shl 4) + (S[I] and $FF)) and $FFFFFFFF;
    G := H and $F0000000;
    if G <> 0 then
      H := H xor (G shr 24);
    H := H and (not G);
  end;
  Result := H and $FFFFFFFF;
end;

function U16(const S: string; AAt: Int64): Int;
var
  At: Int;
begin
  At := Int(AAt);
  Result := (S[At] and $FF) or ((S[At + 1] and $FF) shl 8);
end;

function U32(const S: string; AAt: Int64): Int64;
begin
  Result := Int64(U16(S, AAt)) or (Int64(U16(S, AAt + 2)) shl 16);
end;

function U64(const S: string; AAt: Int64): Int64;
begin
  Result := U32(S, AAt) or (U32(S, AAt + 4) shl 32);
end;

function StrZ(const S: string; AFrom, ALimit: Int64): string;
var
  E, From: Int;
begin
  From := Int(AFrom);
  E := From;
  while (E < ALimit) and (S[E] <> 0) do
    E := E + 1;
  Result := Copy(S, From, E - From);
end;

function AlignUp(AVal, AAlign: Int64): Int64;
var
  Rest: Int64;
begin
  Result := AVal;
  if AAlign <= 1 then
    Exit;
  Rest := AVal mod AAlign;
  if Rest <> 0 then
    Result := AVal + (AAlign - Rest);
end;

function IsCName(const S: string): Boolean;
var
  I, C: Int;
begin
  Result := Length(S) > 0;
  for I := 0 to Length(S) - 1 do
  begin
    C := S[I];
    if not (((C >= 65) and (C <= 90)) or ((C >= 97) and (C <= 122)) or (C = 95) or
            ((I > 0) and (C >= 48) and (C <= 57))) then
    begin
      Result := False;
      Exit;
    end;
  end;
end;

{ ---- TInObject ---- }

constructor TInObject.Create(const AName, ABytes: string);
var
  ShOff: Int64;
  ShNum, ShStr, I, J, N: Int;
  H, E: Int64;
  S: TInSection;
  Y: TInSymbol;
  R: TInReloc;
  NamesAt, NamesEnd, Info: Int64;
begin
  inherited Create();
  Name := AName;
  Bytes := ABytes;
  SecCount := 0;
  SymCount := 0;
  RelCount := 0;
  if (Length(ABytes) < 64) or (ABytes[0] <> $7F) or (ABytes[1] <> 69) or
     (ABytes[2] <> 76) or (ABytes[3] <> 70) then
    raise EMirLink.Create(AName + ': not an ELF file');
  if (ABytes[4] <> 2) or (ABytes[5] <> 1) or (U16(ABytes, 16) <> 1) or
     (U16(ABytes, 18) <> 62) then
    raise EMirLink.Create(AName + ': not a relocatable x86-64 object');
  ShOff := U64(ABytes, 40);
  ShNum := U16(ABytes, 60);
  ShStr := U16(ABytes, 62);
  if (U16(ABytes, 58) <> 64) or (ShNum <= 0) or (ShOff <= 0) or
     (ShOff + Int64(ShNum) * 64 > Length(ABytes)) or (ShStr <= 0) or (ShStr >= ShNum) then
    raise EMirLink.Create(AName + ': bad section header table');
  SetLength(Secs, ShNum);
  SecCount := ShNum;
  for I := 0 to ShNum - 1 do
  begin
    H := ShOff + Int64(I) * 64;
    S.Name := '';
    S.Typ := Int(U32(ABytes, H + 4));
    S.Flags := U64(ABytes, H + 8);
    S.At := U64(ABytes, H + 24);
    S.Size := U64(ABytes, H + 32);
    S.Link := Int(U32(ABytes, H + 40));
    S.Info := Int(U32(ABytes, H + 44));
    S.Align := U64(ABytes, H + 48);
    S.Merged := -1;
    S.Offset := 0;
    if (S.Typ <> SHT_NOBITS) and (S.Typ <> 0) and (S.At + S.Size > Length(ABytes)) then
      raise EMirLink.Create(AName + ': section ' + IntToStr(I) + ' runs past the file');
    Secs[I] := S;
  end;
  NamesAt := Secs[ShStr].At;
  NamesEnd := NamesAt + Secs[ShStr].Size;
  for I := 0 to ShNum - 1 do
  begin
    S := Secs[I];
    S.Name := StrZ(ABytes, NamesAt + U32(ABytes, ShOff + Int64(I) * 64), NamesEnd);
    Secs[I] := S;
  end;
  for I := 0 to ShNum - 1 do
    if Secs[I].Typ = SHT_SYMTAB then
    begin
      if (Secs[I].Link <= 0) or (Secs[I].Link >= ShNum) then
        raise EMirLink.Create(AName + ': the symbol table has no names');
      NamesAt := Secs[Secs[I].Link].At;
      NamesEnd := NamesAt + Secs[Secs[I].Link].Size;
      N := Int(Secs[I].Size div 24);
      SetLength(Syms, SymCount + N);
      for J := 0 to N - 1 do
      begin
        E := Secs[I].At + Int64(J) * 24;
        Y.Name := StrZ(ABytes, NamesAt + U32(ABytes, E), NamesEnd);
        Info := ABytes[Int(E) + 4] and $FF;
        Y.Bind := Int(Info shr 4);
        Y.Typ := Int(Info and $F);
        Y.Shndx := U16(ABytes, E + 6);
        Y.Value := U64(ABytes, E + 8);
        Y.Size := U64(ABytes, E + 16);
        Syms[SymCount] := Y;
        SymCount := SymCount + 1;
      end;
    end;
  for I := 0 to ShNum - 1 do
    if Secs[I].Typ = SHT_RELA then
    begin
      N := Int(Secs[I].Size div 24);
      SetLength(Rels, RelCount + N);
      for J := 0 to N - 1 do
      begin
        E := Secs[I].At + Int64(J) * 24;
        Info := U64(ABytes, E + 8);
        R.Target := Secs[I].Info;
        R.Offset := U64(ABytes, E);
        R.Sym := Int((Info shr 32) and $FFFFFFFF);
        R.Typ := Int(Info and $FFFFFFFF);
        R.Addend := U64(ABytes, E + 16);
        if (R.Sym < 0) or (R.Sym >= SymCount) then
          raise EMirLink.Create(AName + ': a relocation names a symbol that is not there');
        Rels[RelCount] := R;
        RelCount := RelCount + 1;
      end;
    end;
end;

destructor TInObject.Destroy;
begin
  SetLength(Secs, 0);
  SetLength(Syms, 0);
  SetLength(Rels, 0);
  inherited Destroy();
end;

{ ---- TOutSection ---- }

constructor TOutSection.Create;
begin
  inherited Create();
  Data := TObjBytes.Create();
  Align := 1;
  Size := 0;
  Addr := -1;
  Number := 0;
end;

destructor TOutSection.Destroy;
begin
  Data.Free();
  inherited Destroy();
end;

{ ---- TMirLinker ---- }

constructor TMirLinker.Create;
begin
  inherited Create();
  FObjects := TList<TInObject>.Create();
  FOut := TList<TOutSection>.Create();
  FByName := TDictionary<string, Int>.Create();
  FPlaced := TList<TOutSection>.Create();
  FGlobal := TDictionary<string, Int>.Create();
  FGCount := 0;
  FBase := $400000;
  FPage := $1000;
  FTlsAddr := 0;
  FTlsSize := 0;
  FTlsAlign := 1;
  FTlsFile := 0;
  FDynamic := False;
  FNeeded := TStringList.Create();
  FPltNames := TStringList.Create();
  FPltIndex := TDictionary<string, Int>.Create();
  FDynNames := TStringList.Create();
  FInterp := TObjBytes.Create();
  FHash := TObjBytes.Create();
  FDynSym := TObjBytes.Create();
  FDynStr := TObjBytes.Create();
  FRelaDyn := TObjBytes.Create();
  FRelaPlt := TObjBytes.Create();
  FPlt := TObjBytes.Create();
  FDynData := TObjBytes.Create();
  FGot := TObjBytes.Create();
  FNeededDyn := TObjBytes.Create();
  FRelCount := 0;
  FAbsCount := 0;
  FInitSize := 0;
  FFiniSize := 0;
end;

destructor TMirLinker.Destroy;
var
  I: Int;
begin
  for I := 0 to FOut.Count - 1 do
    FOut.Get(I).Free();
  for I := 0 to FObjects.Count - 1 do
    FObjects.Get(I).Free();
  SetLength(FGAddr, 0);
  SetLength(FGWeak, 0);
  SetLength(FRelAt, 0);
  SetLength(FRelVal, 0);
  FNeededDyn.Free();
  FGot.Free();
  FDynData.Free();
  FPlt.Free();
  FRelaPlt.Free();
  FRelaDyn.Free();
  FDynStr.Free();
  FDynSym.Free();
  FHash.Free();
  FInterp.Free();
  FDynNames.Free();
  FPltIndex.Free();
  FPltNames.Free();
  FNeeded.Free();
  FGlobal.Free();
  FPlaced.Free();
  FByName.Free();
  FOut.Free();
  FObjects.Free();
  inherited Destroy();
end;

function TMirLinker.Wanted(const ASec: TInSection): Boolean;
begin
  Result := False;
  if (ASec.Typ = 0) or (ASec.Typ = SHT_SYMTAB) or (ASec.Typ = SHT_STRTAB) or
     (ASec.Typ = SHT_RELA) then
    Exit;
  if (ASec.Name = '.note.GNU-stack') or (ASec.Name = '.comment') then
    Exit;
  { what is loaded, and the debug information, which rides along unloaded }
  if (ASec.Flags and SHF_ALLOC) <> 0 then
    Result := True
  else
    Result := Copy(ASec.Name, 0, 5) = '.opdf';
end;

procedure TMirLinker.Merge(AObj: TInObject);
var
  I, At: Int;
  S: TInSection;
  M: TOutSection;
  Al, Aligned: Int64;
begin
  for I := 0 to AObj.SecCount - 1 do
  begin
    S := AObj.Secs[I];
    if not Wanted(S) then
      Continue;
    if FByName.TryGetValue(S.Name, At) then
    begin
      M := FOut.Get(At);
      if (M.Typ = SHT_NOBITS) <> (S.Typ = SHT_NOBITS) then
        raise EMirLink.Create('section ' + S.Name +
          ': contributions with and without bytes cannot be joined');
    end
    else
    begin
      M := TOutSection.Create();
      M.Name := S.Name;
      M.Typ := S.Typ;
      M.Flags := S.Flags;
      At := FOut.Count;
      FOut.Add(M);
      FByName.Add(S.Name, At);
    end;
    Al := S.Align;
    if Al < 1 then
      Al := 1;
    if Al > M.Align then
      M.Align := Al;
    Aligned := AlignUp(M.Size, Al);
    if M.Typ <> SHT_NOBITS then
    begin
      M.Data.PadTo(Int(Aligned));
      if S.Size > 0 then
        M.Data.Str(Copy(AObj.Bytes, Int(S.At), Int(S.Size)));
    end;
    S.Merged := At;
    S.Offset := Aligned;
    AObj.Secs[I] := S;
    M.Size := Aligned + S.Size;
  end;
end;

procedure TMirLinker.Add(AObj: TInObject);
var
  I: Int;
begin
  FObjects.Add(AObj);
  Merge(AObj);
  for I := 0 to AObj.RelCount - 1 do
    if AObj.Rels[I].Typ = 1 then
      FAbsCount := FAbsCount + 1;
end;

procedure TMirLinker.SetDynamic(AOn: Boolean);
begin
  FDynamic := AOn;
end;

procedure TMirLinker.NeedLibrary(const ASoname: string);
begin
  if (ASoname = '') or (ASoname = C_LIBRARY) or (FNeeded.IndexOf(ASoname) >= 0) then
    Exit;
  FNeeded.Add(ASoname);
end;

function MirReadBytes(const APath: string): string;
var
  F: TFileInputStream;
  N: Int64;
  Got: Int;
begin
  F := TFileInputStream.Create(APath);
  try
    N := F.Size();
    Result := '';
    if N > 0 then
    begin
      SetLength(Result, Int(N));
      Got := F.Read(PChar(Result), Int(N));
      if Got <> Int(N) then
        raise EMirLink.Create(APath + ': short read');
    end;
  finally
    F.Close();
    F.Free();
  end;
end;

procedure MirWriteProgram(const APath, ABytes: string);
var
  F: TFileOutputStream;
begin
  if FileExists(APath) then
    DeleteFile(APath);
  F := TFileOutputStream.Create(APath);
  try
    F.Write(PChar(ABytes), Length(ABytes));
    F.Flush();
  finally
    F.Close();
    F.Free();
  end;
  _MakeExecutable(APath);
end;

procedure TMirLinker.AddFile(const APath: string);
begin
  Add(TInObject.Create(APath, MirReadBytes(APath)));
end;

procedure TMirLinker.Place(AOut: TOutSection; var AAddr: Int64);
begin
  AAddr := AlignUp(AAddr, AOut.Align);
  AOut.Addr := AAddr;
  FPlaced.Add(AOut);
  AOut.Number := FPlaced.Count;
  AAddr := AAddr + AOut.Size;
end;

procedure TMirLinker.PlaceThread(var AAddr: Int64);
var
  At: Int;
  M: TOutSection;
begin
  FTlsAddr := 0;
  FTlsSize := 0;
  FTlsAlign := 1;
  FTlsFile := 0;
  { the thread image, then its zero-filled tail: the block runs from the
    start of the one to the end of the other, rounded up to its alignment }
  if FByName.TryGetValue('.tdata', At) then
  begin
    M := FOut.Get(At);
    Place(M, AAddr);
    FTlsAddr := M.Addr;
    FTlsFile := M.Size;
    FTlsSize := M.Size;
    if M.Align > FTlsAlign then
      FTlsAlign := M.Align;
  end;
  if FByName.TryGetValue('.tbss', At) then
  begin
    M := FOut.Get(At);
    Place(M, AAddr);
    if FTlsAddr = 0 then
      FTlsAddr := M.Addr;
    FTlsSize := M.Addr + M.Size - FTlsAddr;
    if M.Align > FTlsAlign then
      FTlsAlign := M.Align;
  end;
  FTlsSize := AlignUp(FTlsSize, FTlsAlign);
end;

procedure TMirLinker.Layout();
var
  I: Int;
  M: TOutSection;
  Addr: Int64;
  Tls, Alloc, Exec, Wr: Boolean;
begin
  Tls := False;
  for I := 0 to FOut.Count - 1 do
    if (FOut.Get(I).Flags and SHF_TLS) <> 0 then
      Tls := True;
  { the headers share the first page with the code }
  if Tls then
    Addr := FBase + 64 + 3 * 56
  else
    Addr := FBase + 64 + 2 * 56;
  for I := 0 to FOut.Count - 1 do
  begin
    M := FOut.Get(I);
    if ((M.Flags and SHF_ALLOC) <> 0) and ((M.Flags and SHF_EXEC) <> 0) then
      Place(M, Addr);
  end;
  for I := 0 to FOut.Count - 1 do
  begin
    M := FOut.Get(I);
    Alloc := (M.Flags and SHF_ALLOC) <> 0;
    Exec := (M.Flags and SHF_EXEC) <> 0;
    Wr := (M.Flags and SHF_WRITE) <> 0;
    if Alloc and (not Exec) and (not Wr) then
      Place(M, Addr);
  end;
  Addr := AlignUp(Addr, FPage);
  for I := 0 to FOut.Count - 1 do
  begin
    M := FOut.Get(I);
    Alloc := (M.Flags and SHF_ALLOC) <> 0;
    Wr := (M.Flags and SHF_WRITE) <> 0;
    if Alloc and Wr and (M.Typ <> SHT_NOBITS) and ((M.Flags and SHF_TLS) = 0) then
      Place(M, Addr);
  end;
  PlaceThread(Addr);
  for I := 0 to FOut.Count - 1 do
  begin
    M := FOut.Get(I);
    Alloc := (M.Flags and SHF_ALLOC) <> 0;
    Wr := (M.Flags and SHF_WRITE) <> 0;
    if Alloc and Wr and (M.Typ = SHT_NOBITS) and ((M.Flags and SHF_TLS) = 0) then
      Place(M, Addr);
  end;
end;

{ the address of an object's section, -1 when it was left out or not loaded }
function TMirLinker.BaseOf(AObj: TInObject; AShndx: Int): Int64;
var
  S: TInSection;
  M: TOutSection;
begin
  Result := -1;
  if (AShndx <= 0) or (AShndx >= AObj.SecCount) then
    Exit;
  S := AObj.Secs[AShndx];
  if S.Merged < 0 then
    Exit;
  M := FOut.Get(S.Merged);
  if M.Addr < 0 then
    Exit;
  Result := M.Addr + S.Offset;
end;

procedure TMirLinker.Globals();
var
  Oi, Si, At: Int;
  Obj: TInObject;
  Y: TInSymbol;
  Base: Int64;
begin
  for Oi := 0 to FObjects.Count - 1 do
  begin
    Obj := FObjects.Get(Oi);
    for Si := 0 to Obj.SymCount - 1 do
    begin
      Y := Obj.Syms[Si];
      if (Y.Bind <> STB_GLOBAL) and (Y.Bind <> STB_WEAK) then
        Continue;
      if (Y.Name = '') or (Y.Shndx = 0) or (Y.Shndx = SHN_ABS) or (Y.Shndx = SHN_COMMON) then
        Continue;
      Base := BaseOf(Obj, Y.Shndx);
      if Base < 0 then
        Continue;
      if FGlobal.TryGetValue(Y.Name, At) then
      begin
        { a strong definition takes the place of a weak one; otherwise the
          first one stands }
        if (Y.Bind = STB_GLOBAL) and FGWeak[At] then
        begin
          FGAddr[At] := Base + Y.Value;
          FGWeak[At] := False;
        end;
        Continue;
      end;
      if FGCount = Length(FGAddr) then
      begin
        SetLength(FGAddr, FGCount * 2 + 256);
        SetLength(FGWeak, FGCount * 2 + 256);
      end;
      FGAddr[FGCount] := Base + Y.Value;
      FGWeak[FGCount] := Y.Bind = STB_WEAK;
      FGlobal.Add(Y.Name, FGCount);
      FGCount := FGCount + 1;
    end;
  end;
end;

procedure TMirLinker.Synth(const AName: string; AAddr: Int64);
begin
  if FGlobal.ContainsKey(AName) then
    Exit;
  if FGCount = Length(FGAddr) then
  begin
    SetLength(FGAddr, FGCount * 2 + 256);
    SetLength(FGWeak, FGCount * 2 + 256);
  end;
  FGAddr[FGCount] := AAddr;
  FGWeak[FGCount] := False;
  FGlobal.Add(AName, FGCount);
  FGCount := FGCount + 1;
end;

{ the symbols a linker gives: the ends of the data, and the bounds of every
  section whose name is an identifier (the unwind tables are found so) }
procedure TMirLinker.Synthesized();
var
  I: Int;
  M: TOutSection;
  DataEnd, ZeroStart, ZeroEnd, WriteBase: Int64;
begin
  DataEnd := FBase;
  ZeroStart := -1;
  ZeroEnd := FBase;
  WriteBase := -1;
  for I := 0 to FPlaced.Count - 1 do
  begin
    M := FPlaced.Get(I);
    if (M.Flags and SHF_WRITE) = 0 then
      Continue;
    if WriteBase < 0 then
      WriteBase := M.Addr;
    if M.Typ = SHT_NOBITS then
    begin
      if ZeroStart < 0 then
        ZeroStart := M.Addr;
    end
    else if M.Addr + M.Size > DataEnd then
      DataEnd := M.Addr + M.Size;
    if M.Addr + M.Size > ZeroEnd then
      ZeroEnd := M.Addr + M.Size;
  end;
  if ZeroStart < 0 then
    ZeroStart := DataEnd;
  if WriteBase < 0 then
    WriteBase := DataEnd;
  Synth('_GLOBAL_OFFSET_TABLE_', WriteBase);
  Synth('__bss_start', ZeroStart);
  Synth('_edata', DataEnd);
  Synth('_end', ZeroEnd);
  Synth('__TMC_END__', ZeroEnd);
  for I := 0 to FPlaced.Count - 1 do
  begin
    M := FPlaced.Get(I);
    if IsCName(M.Name) then
    begin
      Synth('__start_' + M.Name, M.Addr);
      Synth('__stop_' + M.Name, M.Addr + M.Size);
    end;
  end;
end;

function TMirLinker.IsSynth(const AName: string): Boolean;
var
  Rest: string;
begin
  Result := (AName = '_GLOBAL_OFFSET_TABLE_') or (AName = '__bss_start') or
    (AName = '_edata') or (AName = '_end') or (AName = '__TMC_END__');
  if Result then
    Exit;
  Rest := '';
  if Copy(AName, 0, 8) = '__start_' then
    Rest := Copy(AName, 8, Length(AName) - 8)
  else if Copy(AName, 0, 7) = '__stop_' then
    Rest := Copy(AName, 7, Length(AName) - 7);
  Result := (Rest <> '') and IsCName(Rest) and FByName.ContainsKey(Rest);
end;

function TMirLinker.Unresolved(ANames: TStringList): Int;
var
  Oi, Si: Int;
  Obj: TInObject;
  Y: TInSymbol;
  Defined, Seen: TDictionary<string, Boolean>;
begin
  Result := 0;
  Defined := TDictionary<string, Boolean>.Create();
  Seen := TDictionary<string, Boolean>.Create();
  try
    for Oi := 0 to FObjects.Count - 1 do
    begin
      Obj := FObjects.Get(Oi);
      for Si := 0 to Obj.SymCount - 1 do
      begin
        Y := Obj.Syms[Si];
        if (Y.Shndx <> 0) and (Y.Bind <> STB_LOCAL) and (Y.Name <> '') and
           not Defined.ContainsKey(Y.Name) then
          Defined.Add(Y.Name, True);
      end;
    end;
    for Oi := 0 to FObjects.Count - 1 do
    begin
      Obj := FObjects.Get(Oi);
      for Si := 0 to Obj.SymCount - 1 do
      begin
        Y := Obj.Syms[Si];
        if (Y.Shndx <> 0) or (Y.Name = '') or (Y.Bind <> STB_GLOBAL) then
          Continue;
        if Seen.ContainsKey(Y.Name) then
          Continue;
        Seen.Add(Y.Name, True);
        if IsSynth(Y.Name) or Defined.ContainsKey(Y.Name) then
          Continue;
        ANames.Add(Y.Name);
        Result := Result + 1;
      end;
    end;
  finally
    Seen.Free();
    Defined.Free();
  end;
end;

function TMirLinker.AddrOf(AObj: TInObject; ASym: Int): Int64;
var
  Y: TInSymbol;
  At: Int;
  Base: Int64;
begin
  Y := AObj.Syms[ASym];
  if (Y.Shndx <> 0) and (Y.Shndx <> SHN_ABS) and (Y.Shndx <> SHN_COMMON) then
  begin
    { a global defined here too goes to the one copy the table chose }
    if ((Y.Bind = STB_GLOBAL) or (Y.Bind = STB_WEAK)) and FGlobal.TryGetValue(Y.Name, At) then
    begin
      Result := FGAddr[At];
      Exit;
    end;
    Base := BaseOf(AObj, Y.Shndx);
    if Base < 0 then
      raise EMirLink.Create(AObj.Name + ': symbol ' + Y.Name +
        ' is in a section that is not loaded');
    Result := Base + Y.Value;
    Exit;
  end;
  if Y.Shndx = SHN_ABS then
  begin
    Result := Y.Value;
    Exit;
  end;
  if FGlobal.TryGetValue(Y.Name, At) then
  begin
    Result := FGAddr[At];
    Exit;
  end;
  if Y.Bind = STB_WEAK then
  begin
    Result := 0;
    Exit;
  end;
  raise EMirLink.Create('undefined reference to ' + Y.Name);
end;

procedure TMirLinker.Relocate();
var
  Oi, Ri: Int;
  Obj: TInObject;
  R: TInReloc;
  S: TInSection;
  M: TOutSection;
  At: Int;
  Where, V: Int64;
begin
  for Oi := 0 to FObjects.Count - 1 do
  begin
    Obj := FObjects.Get(Oi);
    for Ri := 0 to Obj.RelCount - 1 do
    begin
      R := Obj.Rels[Ri];
      if (R.Target <= 0) or (R.Target >= Obj.SecCount) then
        Continue;
      S := Obj.Secs[R.Target];
      if S.Merged < 0 then
        Continue;
      M := FOut.Get(S.Merged);
      if M.Addr < 0 then
        Continue;
      if R.Typ = 0 then
        Continue;
      At := Int(S.Offset + R.Offset);
      Where := M.Addr + S.Offset + R.Offset;
      if M.Typ = SHT_NOBITS then
        raise EMirLink.Create(Obj.Name + ': a relocation in a section without bytes');
      case R.Typ of
        2, 4:
          begin
            V := AddrOf(Obj, R.Sym) + R.Addend - Where;
            M.Data.Patch32(At, V and $FFFFFFFF);
          end;
        1:
          begin
            V := AddrOf(Obj, R.Sym) + R.Addend;
            M.Data.Patch64(At, V);
            if FDynamic then
            begin
              { the loader adds where the program was put }
              if FRelCount = Length(FRelAt) then
              begin
                SetLength(FRelAt, FRelCount * 2 + 1024);
                SetLength(FRelVal, FRelCount * 2 + 1024);
              end;
              FRelAt[FRelCount] := Where;
              FRelVal[FRelCount] := V;
              FRelCount := FRelCount + 1;
            end;
          end;
        10:
          begin
            V := AddrOf(Obj, R.Sym) + R.Addend;
            if (V < 0) or (V > $FFFFFFFF) then
              raise EMirLink.Create(Obj.Name + ': a 32-bit address overflows against ' +
                Obj.Syms[R.Sym].Name);
            M.Data.Patch32(At, V);
          end;
        11:
          begin
            V := AddrOf(Obj, R.Sym) + R.Addend;
            if (V < -2147483648) or (V > 2147483647) then
              raise EMirLink.Create(Obj.Name + ': a 32-bit address overflows against ' +
                Obj.Syms[R.Sym].Name);
            M.Data.Patch32(At, V and $FFFFFFFF);
          end;
        23:
          begin
            { from the thread pointer, which is at the end of the block,
              down to the variable }
            V := AddrOf(Obj, R.Sym) - FTlsAddr + R.Addend - FTlsSize;
            M.Data.Patch32(At, V and $FFFFFFFF);
          end;
      else
        raise EMirLink.Create(Obj.Name + ': relocation type ' + IntToStr(R.Typ) +
          ' cannot be settled without the dynamic loader');
      end;
    end;
  end;
end;

type
  TOutSym = record
    Name: string;
    Value: Int64;
    Size: Int64;
    Bind: Int;
    Typ: Int;
    Sec: Int;
    Local: Boolean;
  end;
  TKeys = array of Int64;

procedure SortKeys(var A: TKeys; ACount: Int);
var
  I, Root, Child, Last: Int;
  T: Int64;
begin
  for I := ACount div 2 - 1 downto 0 do
  begin
    Root := I;
    Last := ACount - 1;
    while 2 * Root + 1 <= Last do
    begin
      Child := 2 * Root + 1;
      if (Child < Last) and (A[Child] < A[Child + 1]) then
        Child := Child + 1;
      if A[Root] >= A[Child] then
        Break;
      T := A[Root];
      A[Root] := A[Child];
      A[Child] := T;
      Root := Child;
    end;
  end;
  for I := ACount - 1 downto 1 do
  begin
    T := A[0];
    A[0] := A[I];
    A[I] := T;
    Root := 0;
    Last := I - 1;
    while 2 * Root + 1 <= Last do
    begin
      Child := 2 * Root + 1;
      if (Child < Last) and (A[Child] < A[Child + 1]) then
        Child := Child + 1;
      if A[Root] >= A[Child] then
        Break;
      T := A[Root];
      A[Root] := A[Child];
      A[Child] := T;
      Root := Child;
    end;
  end;
end;

{ The executable's symbol table, for tools: every named definition in a
  loaded section, the local ones first (the assembler's .L labels left out),
  each global once.  A symbol without a type takes it from its section, and
  its size is the distance to the next symbol of the section.  Returns the
  index of the first global. }
function TMirLinker.SymbolTable(ATab, ANames: TObjBytes): Int;
var
  All: array of TOutSym;
  N, Oi, Si, I, At, Lo, Hi, Mid, Pass, Locals: Int;
  Obj: TInObject;
  Y: TInSymbol;
  S: TInSection;
  M: TOutSection;
  O: TOutSym;
  Base, Key, Mask, V: Int64;
  Index: TDictionary<string, Int>;
  Keys: TKeys;
begin
  N := 0;
  Locals := 0;
  Index := TDictionary<string, Int>.Create();
  try
    for Oi := 0 to FObjects.Count - 1 do
    begin
      Obj := FObjects.Get(Oi);
      for Si := 0 to Obj.SymCount - 1 do
      begin
        Y := Obj.Syms[Si];
        if Y.Name = '' then
          Continue;
        if (Y.Typ <> 0) and (Y.Typ <> 1) and (Y.Typ <> 2) and (Y.Typ <> 6) then
          Continue;
        if (Y.Shndx = 0) or (Y.Shndx = SHN_ABS) or (Y.Shndx = SHN_COMMON) then
          Continue;
        if (Y.Bind = STB_LOCAL) and (Copy(Y.Name, 0, 2) = '.L') then
          Continue;
        Base := BaseOf(Obj, Y.Shndx);
        if Base < 0 then
          Continue;
        S := Obj.Secs[Y.Shndx];
        M := FOut.Get(S.Merged);
        At := -1;
        if Y.Bind <> STB_LOCAL then
        begin
          if Index.TryGetValue(Y.Name, At) then
          begin
            if (Y.Bind <> STB_GLOBAL) or (All[At].Bind = STB_GLOBAL) then
              Continue;
          end
          else
            At := -1;
        end;
        if At < 0 then
        begin
          if N = Length(All) then
            SetLength(All, N * 2 + 1024);
          At := N;
          N := N + 1;
          if Y.Bind = STB_LOCAL then
            Locals := Locals + 1
          else
            Index.Add(Y.Name, At);
        end;
        O.Name := Y.Name;
        O.Value := Base + Y.Value;
        O.Size := Y.Size;
        O.Bind := Y.Bind;
        O.Sec := M.Number;
        O.Local := Y.Bind = STB_LOCAL;
        if (M.Flags and SHF_TLS) <> 0 then
          O.Typ := 6
        else if Y.Typ <> 0 then
          O.Typ := Y.Typ
        else if (M.Flags and SHF_EXEC) <> 0 then
          O.Typ := 2
        else
          O.Typ := 1;
        All[At] := O;
      end;
    end;

    Mask := (Int64(1) shl KEY_SHIFT) - 1;
    SetLength(Keys, N);
    for I := 0 to N - 1 do
      Keys[I] := (Int64(All[I].Sec) shl KEY_SHIFT) or All[I].Value;
    SortKeys(Keys, N);
    for I := 0 to N - 1 do
    begin
      O := All[I];
      if O.Size > 0 then
        Continue;
      Key := (Int64(O.Sec) shl KEY_SHIFT) or O.Value;
      Lo := 0;
      Hi := N;
      while Lo < Hi do
      begin
        Mid := (Lo + Hi) div 2;
        if Keys[Mid] <= Key then
          Lo := Mid + 1
        else
          Hi := Mid;
      end;
      if (Lo < N) and ((Keys[Lo] shr KEY_SHIFT) = O.Sec) then
        O.Size := (Keys[Lo] and Mask) - O.Value
      else
      begin
        M := FPlaced.Get(O.Sec - 1);
        O.Size := M.Addr + M.Size - O.Value;
      end;
      All[I] := O;
    end;

    ATab.Zeros(24);
    ANames.Push(0);
    for Pass := 0 to 1 do
      for I := 0 to N - 1 do
      begin
        O := All[I];
        if O.Local and (Pass = 1) then
          Continue;
        if (not O.Local) and (Pass = 0) then
          Continue;
        V := O.Value;
        if O.Typ = 6 then
          V := V - FTlsAddr;
        ATab.Push32(ANames.Count);
        ANames.Str(O.Name);
        ANames.Push(0);
        ATab.Push((O.Bind shl 4) or O.Typ);
        ATab.Push(0);
        ATab.Push16(O.Sec);
        ATab.Push64(V);
        ATab.Push64(O.Size);
      end;
    Result := 1 + Locals;
  finally
    SetLength(Keys, 0);
    SetLength(All, 0);
    Index.Free();
  end;
end;

function TMirLinker.Image(AEntry: Int64): string;
var
  B, Tab, Names, SecNames: TObjBytes;
  I, Headers, FirstGlobal, TabAt, NamesAt, SecNamesAt, Count: Int;
  TabName, NamesName, SecNamesName: Int;
  NameAt: array of Int;
  M: TOutSection;
  ExecLo, ExecHi, WriteLo, WriteMemHi, WriteFileHi: Int64;
  HasWrite: Boolean;
begin
  ExecLo := -1;
  ExecHi := FBase;
  WriteLo := -1;
  WriteMemHi := FBase;
  WriteFileHi := FBase;
  for I := 0 to FPlaced.Count - 1 do
  begin
    M := FPlaced.Get(I);
    if (M.Flags and SHF_WRITE) <> 0 then
    begin
      if WriteLo < 0 then
        WriteLo := M.Addr;
      if M.Addr + M.Size > WriteMemHi then
        WriteMemHi := M.Addr + M.Size;
      if (M.Typ <> SHT_NOBITS) and (M.Addr + M.Size > WriteFileHi) then
        WriteFileHi := M.Addr + M.Size;
    end
    else
    begin
      if ExecLo < 0 then
        ExecLo := M.Addr;
      if M.Addr + M.Size > ExecHi then
        ExecHi := M.Addr + M.Size;
    end;
  end;
  if ExecLo < 0 then
    ExecLo := FBase + 64;
  { no written data, no second run }
  HasWrite := WriteLo >= 0;
  if not HasWrite then
  begin
    WriteLo := ExecHi;
    WriteFileHi := ExecHi;
    WriteMemHi := ExecHi;
  end;
  Headers := 1;
  if HasWrite then
    Headers := Headers + 1;
  if FTlsSize > 0 then
    Headers := Headers + 1;

  B := TObjBytes.Create();
  Tab := TObjBytes.Create();
  Names := TObjBytes.Create();
  SecNames := TObjBytes.Create();
  try
    B.Push($7F);
    B.Push(69);
    B.Push(76);
    B.Push(70);
    B.Push(2);
    B.Push(1);
    B.Push(1);
    B.Push(0);
    B.Zeros(8);
    B.Push16(2);
    B.Push16(62);
    B.Push32(1);
    B.Push64(AEntry);
    B.Push64(64);
    B.Push64(0);
    B.Push32(0);
    B.Push16(64);
    B.Push16(56);
    B.Push16(Headers);
    B.Push16(64);
    B.Push16(0);
    B.Push16(0);
    { the code and the read-only data, with the headers }
    B.Push32(1);
    B.Push32(5);
    B.Push64(0);
    B.Push64(FBase);
    B.Push64(FBase);
    B.Push64(ExecHi - FBase);
    B.Push64(ExecHi - FBase);
    B.Push64(FPage);
    if HasWrite then
    begin
      B.Push32(1);
      B.Push32(6);
      B.Push64(WriteLo - FBase);
      B.Push64(WriteLo);
      B.Push64(WriteLo);
      B.Push64(WriteFileHi - WriteLo);
      B.Push64(WriteMemHi - WriteLo);
      B.Push64(FPage);
    end;
    if FTlsSize > 0 then
    begin
      B.Push32(7);
      B.Push32(4);
      B.Push64(FTlsAddr - FBase);
      B.Push64(FTlsAddr);
      B.Push64(FTlsAddr);
      B.Push64(FTlsFile);
      B.Push64(FTlsSize);
      B.Push64(FTlsAlign);
    end;
    B.PadTo(Int(ExecLo - FBase));
    B.PadTo(Int(WriteFileHi - FBase));
    for I := 0 to FPlaced.Count - 1 do
    begin
      M := FPlaced.Get(I);
      if M.Typ <> SHT_NOBITS then
        B.PutAt(Int(M.Addr - FBase), M.Data);
    end;

    FirstGlobal := SymbolTable(Tab, Names);
    B.PadTo(Int(AlignUp(B.Count, 8)));
    TabAt := B.Count;
    B.Buf(Tab);
    NamesAt := B.Count;
    B.Buf(Names);

    SecNames.Push(0);
    SetLength(NameAt, FPlaced.Count);
    for I := 0 to FPlaced.Count - 1 do
    begin
      NameAt[I] := SecNames.Count;
      SecNames.Str(FPlaced.Get(I).Name);
      SecNames.Push(0);
    end;
    TabName := SecNames.Count;
    SecNames.Str('.symtab');
    SecNames.Push(0);
    NamesName := SecNames.Count;
    SecNames.Str('.strtab');
    SecNames.Push(0);
    SecNamesName := SecNames.Count;
    SecNames.Str('.shstrtab');
    SecNames.Push(0);
    SecNamesAt := B.Count;
    B.Buf(SecNames);
    B.PadTo(Int(AlignUp(B.Count, 8)));
    Count := FPlaced.Count + 4;
    B.Patch64(40, B.Count);
    B.Patch16(60, Count);
    B.Patch16(62, Count - 1);

    B.Zeros(64);
    for I := 0 to FPlaced.Count - 1 do
    begin
      M := FPlaced.Get(I);
      B.Push32(NameAt[I]);
      B.Push32(M.Typ);
      B.Push64(M.Flags);
      B.Push64(M.Addr);
      if M.Typ = SHT_NOBITS then
        B.Push64(WriteFileHi - FBase)
      else
        B.Push64(M.Addr - FBase);
      B.Push64(M.Size);
      B.Push32(0);
      B.Push32(0);
      B.Push64(M.Align);
      B.Push64(0);
    end;
    B.Push32(TabName);
    B.Push32(SHT_SYMTAB);
    B.Push64(0);
    B.Push64(0);
    B.Push64(TabAt);
    B.Push64(Tab.Count);
    B.Push32(FPlaced.Count + 2);
    B.Push32(FirstGlobal);
    B.Push64(8);
    B.Push64(24);
    B.Push32(NamesName);
    B.Push32(SHT_STRTAB);
    B.Push64(0);
    B.Push64(0);
    B.Push64(NamesAt);
    B.Push64(Names.Count);
    B.Push32(0);
    B.Push32(0);
    B.Push64(1);
    B.Push64(0);
    B.Push32(SecNamesName);
    B.Push32(SHT_STRTAB);
    B.Push64(0);
    B.Push64(0);
    B.Push64(SecNamesAt);
    B.Push64(SecNames.Count);
    B.Push32(0);
    B.Push32(0);
    B.Push64(1);
    B.Push64(0);
    Result := B.AsString();
  finally
    SetLength(NameAt, 0);
    SecNames.Free();
    Names.Free();
    Tab.Free();
    B.Free();
  end;
end;

{ ---- a program the loader finishes ---- }

function TMirLinker.DynStr(const S: string): Int;
begin
  if S = '' then
  begin
    Result := 0;
    Exit;
  end;
  Result := FDynStr.Count;
  FDynStr.Str(S);
  FDynStr.Push(0);
end;

{ The symbols no object defines, in the order they are first met: each is
  taken to be a routine of a library, and gets a stub.  A name met first as
  a weak reference is passed over for good, as upstream passes it over. }
procedure TMirLinker.Externals();
var
  Oi, Si: Int;
  Obj: TInObject;
  Y: TInSymbol;
  Defined, Seen: TDictionary<string, Boolean>;
begin
  Defined := TDictionary<string, Boolean>.Create();
  Seen := TDictionary<string, Boolean>.Create();
  try
    for Oi := 0 to FObjects.Count - 1 do
    begin
      Obj := FObjects.Get(Oi);
      for Si := 0 to Obj.SymCount - 1 do
      begin
        Y := Obj.Syms[Si];
        if (Y.Shndx <> 0) and (Y.Shndx <> SHN_COMMON) and (Y.Name <> '') and
           not Defined.ContainsKey(Y.Name) then
          Defined.Add(Y.Name, True);
      end;
    end;
    for Oi := 0 to FObjects.Count - 1 do
    begin
      Obj := FObjects.Get(Oi);
      for Si := 0 to Obj.SymCount - 1 do
      begin
        Y := Obj.Syms[Si];
        if (Y.Shndx <> 0) or (Y.Name = '') or (Y.Bind = STB_LOCAL) then
          Continue;
        if Seen.ContainsKey(Y.Name) then
          Continue;
        Seen.Add(Y.Name, True);
        if IsSynth(Y.Name) or Defined.ContainsKey(Y.Name) or (Y.Bind = STB_WEAK) then
          Continue;
        FPltIndex.Add(Y.Name, FPltNames.Count);
        FPltNames.Add(Y.Name);
      end;
    end;
  finally
    Seen.Free();
    Defined.Free();
  end;
end;

{ The tables the loader reads, before any address is known: the names, the
  symbols, their hash table, the stubs and their slots. }
procedure TMirLinker.DynTables();
var
  I, N, Buckets, B: Int;
  Bucket, Chain: array of Int;
begin
  FInterp.Str(LOADER);
  FInterp.Push(0);
  FDynStr.Push(0);
  DynStr(C_LIBRARY);
  for I := 0 to FNeeded.Count - 1 do
  begin
    FNeededDyn.Push64(1);
    FNeededDyn.Push64(DynStr(FNeeded.Strings[I]));
  end;
  FDynSym.Zeros(24);
  FDynNames.Add('');
  for I := 0 to FPltNames.Count - 1 do
  begin
    FDynSym.Push32(DynStr(FPltNames.Strings[I]));
    FDynNames.Add(FPltNames.Strings[I]);
    FDynSym.Push((STB_GLOBAL shl 4) or 2);
    FDynSym.Push(0);
    FDynSym.Push16(0);
    FDynSym.Push64(0);
    FDynSym.Push64(0);
  end;
  { the hash table of the System V ABI: a chain for each bucket }
  Buckets := FPltNames.Count;
  if Buckets < 1 then
    Buckets := 1;
  N := FDynNames.Count;
  SetLength(Bucket, Buckets);
  SetLength(Chain, N);
  for I := 0 to Buckets - 1 do
    Bucket[I] := 0;
  for I := 0 to N - 1 do
    Chain[I] := 0;
  for I := 1 to N - 1 do
  begin
    B := Int(ElfHash(FDynNames.Strings[I]) mod Buckets);
    Chain[I] := Bucket[B];
    Bucket[B] := I;
  end;
  FHash.Push32(Buckets);
  FHash.Push32(N);
  for I := 0 to Buckets - 1 do
    FHash.Push32(Bucket[I]);
  for I := 0 to N - 1 do
    FHash.Push32(Chain[I]);
  SetLength(Bucket, 0);
  SetLength(Chain, 0);
  { three slots are the loader's own, then one for each stub }
  FGot.Zeros(8 * (3 + FPltNames.Count));
  FPlt.Zeros(16 + 16 * FPltNames.Count);
  for I := 0 to FPltNames.Count - 1 do
  begin
    FRelaPlt.Push64(0);
    FRelaPlt.Push64((Int64(I + 1) shl 32) or 7);
    FRelaPlt.Push64(0);
  end;
end;

procedure TMirLinker.LayoutDyn();
var
  I, J: Int;
  M: TOutSection;
  Addr: Int64;
  At: Int;
  Alloc, Exec, Wr, Tls: Boolean;
begin
  Addr := AlignUp(64 + DYN_HEADERS * 56, 16);
  FInterpAddr := Addr;
  Addr := AlignUp(Addr + FInterp.Count, 8);
  FHashAddr := Addr;
  Addr := AlignUp(Addr + FHash.Count, 8);
  FDynSymAddr := Addr;
  Addr := AlignUp(Addr + FDynSym.Count, 8);
  FDynStrAddr := Addr;
  Addr := AlignUp(Addr + FDynStr.Count, 8);
  { room for every address that may have to be moved; fewer may be listed }
  FRelaDynAddr := Addr;
  Addr := AlignUp(Addr + Int64(FAbsCount) * 24, 8);
  FRelaPltAddr := Addr;
  Addr := AlignUp(Addr + FRelaPlt.Count, 8);
  for I := 0 to FOut.Count - 1 do
  begin
    M := FOut.Get(I);
    Alloc := (M.Flags and SHF_ALLOC) <> 0;
    Exec := (M.Flags and SHF_EXEC) <> 0;
    Wr := (M.Flags and SHF_WRITE) <> 0;
    Tls := (M.Flags and SHF_TLS) <> 0;
    if Alloc and (not Exec) and (not Wr) and (not Tls) then
      Place(M, Addr);
  end;
  Addr := AlignUp(Addr, FPage);
  for I := 0 to FOut.Count - 1 do
  begin
    M := FOut.Get(I);
    if ((M.Flags and SHF_ALLOC) <> 0) and ((M.Flags and SHF_EXEC) <> 0) then
      Place(M, Addr);
  end;
  Addr := AlignUp(Addr, 16);
  FPltAddr := Addr;
  Addr := Addr + FPlt.Count;
  { what the loader writes once and then protects }
  Addr := AlignUp(Addr, FPage);
  FInitAddr := Addr;
  FInitSize := 0;
  if FByName.TryGetValue('.init_array', At) then
  begin
    Place(FOut.Get(At), Addr);
    FInitSize := FOut.Get(At).Size;
  end;
  FFiniAddr := Addr;
  FFiniSize := 0;
  if FByName.TryGetValue('.fini_array', At) then
  begin
    Place(FOut.Get(At), Addr);
    FFiniSize := FOut.Get(At).Size;
  end;
  Addr := AlignUp(Addr, 8);
  FDynAddr := Addr;
  Addr := Addr + DYN_ENTRIES * 16;
  Addr := AlignUp(Addr, 8);
  FGotAddr := Addr;
  Addr := Addr + FGot.Count;
  FGot.Patch64(0, FDynAddr);
  if FPltNames.Count > 0 then
  begin
    { the first stub hands over to the loader's binder: push its second
      slot, jump through its third }
    FPlt.Patch16(0, $35FF);
    FPlt.Patch32(2, ((FGotAddr + 8) - (FPltAddr + 6)) and $FFFFFFFF);
    FPlt.Patch16(6, $25FF);
    FPlt.Patch32(8, ((FGotAddr + 16) - (FPltAddr + 12)) and $FFFFFFFF);
    FPlt.Patch32(12, $00401F0F);
    for I := 0 to FPltNames.Count - 1 do
    begin
      J := 16 + I * 16;
      { jump through the routine's slot; until it is bound the slot leads
        back here, to push the routine's number and go to the first stub }
      FPlt.Patch16(J, $25FF);
      FPlt.Patch32(J + 2, ((FGotAddr + (3 + I) * 8) - (FPltAddr + J + 6)) and $FFFFFFFF);
      FPlt.Patch16(J + 6, $68);
      FPlt.Patch32(J + 7, I);
      FPlt.Patch16(J + 11, $E9);
      FPlt.Patch32(J + 12, (-(J + 16)) and $FFFFFFFF);
      FGot.Patch64((3 + I) * 8, FPltAddr + J + 6);
      FRelaPlt.Patch64(I * 24, FGotAddr + (3 + I) * 8);
      Synth(FPltNames.Strings[I], FPltAddr + J);
    end;
  end;
  Synth('_GLOBAL_OFFSET_TABLE_', FGotAddr);
  { the written data on a page of its own, so that what is protected ends
    on a page's edge }
  Addr := AlignUp(Addr, FPage);
  for I := 0 to FOut.Count - 1 do
  begin
    M := FOut.Get(I);
    if ((M.Flags and SHF_ALLOC) = 0) or ((M.Flags and SHF_WRITE) = 0) or
       ((M.Flags and SHF_TLS) <> 0) or (M.Name = '.init_array') or (M.Name = '.fini_array') then
      Continue;
    if M.Typ <> SHT_NOBITS then
      Place(M, Addr);
  end;
  PlaceThread(Addr);
  for I := 0 to FOut.Count - 1 do
  begin
    M := FOut.Get(I);
    if ((M.Flags and SHF_ALLOC) = 0) or ((M.Flags and SHF_WRITE) = 0) or
       ((M.Flags and SHF_TLS) <> 0) or (M.Name = '.init_array') or (M.Name = '.fini_array') then
      Continue;
    if M.Typ = SHT_NOBITS then
      Place(M, Addr);
  end;
  DynamicSection();
end;

{ .dynamic: what the loader is told.  Every stub is to be bound when the
  program is loaded, since its slots are then protected. }
procedure TMirLinker.DynamicSection();
var
  D: TObjBytes;
begin
  D := FDynData;
  D.Count := 0;
  D.Push64(1);
  D.Push64(1);
  D.Buf(FNeededDyn);
  D.Push64(4);
  D.Push64(FHashAddr);
  D.Push64(5);
  D.Push64(FDynStrAddr);
  D.Push64(6);
  D.Push64(FDynSymAddr);
  D.Push64(10);
  D.Push64(FDynStr.Count);
  D.Push64(11);
  D.Push64(24);
  D.Push64(3);
  D.Push64(FGotAddr);
  D.Push64(2);
  D.Push64(FRelaPlt.Count);
  D.Push64(20);
  D.Push64(7);
  D.Push64(23);
  D.Push64(FRelaPltAddr);
  if FRelaDyn.Count > 0 then
  begin
    D.Push64(7);
    D.Push64(FRelaDynAddr);
    D.Push64(8);
    D.Push64(FRelaDyn.Count);
    D.Push64(9);
    D.Push64(24);
    D.Push64($6FFFFFF9);
    D.Push64(FRelCount);
  end;
  if FInitSize > 0 then
  begin
    D.Push64(25);
    D.Push64(FInitAddr);
    D.Push64(27);
    D.Push64(FInitSize);
  end;
  if FFiniSize > 0 then
  begin
    D.Push64(26);
    D.Push64(FFiniAddr);
    D.Push64(28);
    D.Push64(FFiniSize);
  end;
  D.Push64(21);
  D.Push64(0);
  D.Push64(30);
  D.Push64(8);
  D.Push64($6FFFFFFB);
  D.Push64($08000001);
  D.Push64(0);
  D.Push64(0);
  if D.Count < DYN_ENTRIES * 16 then
    D.PadTo(DYN_ENTRIES * 16);
end;

function TMirLinker.DynImage(AEntry: Int64): string;
var
  B, Tab, Names, SecNames: TObjBytes;
  I, N, FirstGlobal, TabAt, NamesAt, SecNamesAt, Count, Base: Int;
  TabName, NamesName, SecNamesName, IdxDynSym, IdxDynStr, IdxGot: Int;
  NameAt: array of Int;
  M: TOutSection;
  RoHi, ExecLo, ExecHi, RelroLo, RelroHi, DataLo, DataMemHi, DataFileHi, Top, V: Int64;
  LName: TStringList;
  LType, LFlags, LAddr, LSize, LLink, LInfo, LAlign, LEnt: array of Int64;
begin
  RoHi := 0;
  ExecLo := -1;
  ExecHi := 0;
  RelroLo := -1;
  RelroHi := 0;
  DataLo := -1;
  DataMemHi := 0;
  DataFileHi := 0;
  for I := 0 to FPlaced.Count - 1 do
  begin
    M := FPlaced.Get(I);
    if (M.Flags and SHF_ALLOC) = 0 then
      Continue;
    if (M.Flags and SHF_EXEC) <> 0 then
    begin
      if ExecLo < 0 then
        ExecLo := M.Addr;
      if M.Addr + M.Size > ExecHi then
        ExecHi := M.Addr + M.Size;
    end
    else if (M.Flags and SHF_WRITE) <> 0 then
    begin
      if (M.Name = '.init_array') or (M.Name = '.fini_array') then
      begin
        if RelroLo < 0 then
          RelroLo := M.Addr;
        if M.Addr + M.Size > RelroHi then
          RelroHi := M.Addr + M.Size;
      end
      else
      begin
        if DataLo < 0 then
          DataLo := M.Addr;
        if M.Addr + M.Size > DataMemHi then
          DataMemHi := M.Addr + M.Size;
        if (M.Typ <> SHT_NOBITS) and (M.Addr + M.Size > DataFileHi) then
          DataFileHi := M.Addr + M.Size;
      end;
    end
    else if M.Addr + M.Size > RoHi then
      RoHi := M.Addr + M.Size;
  end;
  if FRelaPltAddr + FRelaPlt.Count > RoHi then
    RoHi := FRelaPltAddr + FRelaPlt.Count;
  if FRelaDynAddr + Int64(FAbsCount) * 24 > RoHi then
    RoHi := FRelaDynAddr + Int64(FAbsCount) * 24;
  if FPlt.Count > 0 then
  begin
    if (ExecLo < 0) or (FPltAddr < ExecLo) then
      ExecLo := FPltAddr;
    if FPltAddr + FPlt.Count > ExecHi then
      ExecHi := FPltAddr + FPlt.Count;
  end;
  if RelroLo < 0 then
    RelroLo := FDynAddr;
  if FDynAddr < RelroLo then
    RelroLo := FDynAddr;
  if FDynAddr + FDynData.Count > RelroHi then
    RelroHi := FDynAddr + FDynData.Count;
  if FGotAddr + FGot.Count > RelroHi then
    RelroHi := FGotAddr + FGot.Count;
  if ExecLo < 0 then
    ExecLo := 0;
  if DataLo < 0 then
  begin
    DataLo := RelroHi;
    DataFileHi := RelroHi;
    DataMemHi := RelroHi;
  end;

  B := TObjBytes.Create();
  Tab := TObjBytes.Create();
  Names := TObjBytes.Create();
  SecNames := TObjBytes.Create();
  LName := TStringList.Create();
  try
    B.Push($7F);
    B.Push(69);
    B.Push(76);
    B.Push(70);
    B.Push(2);
    B.Push(1);
    B.Push(1);
    B.Push(0);
    B.Zeros(8);
    B.Push16(3);
    B.Push16(62);
    B.Push32(1);
    B.Push64(AEntry);
    B.Push64(64);
    B.Push64(0);
    B.Push32(0);
    B.Push16(64);
    B.Push16(56);
    B.Push16(DYN_HEADERS);
    B.Push16(64);
    B.Push16(0);
    B.Push16(0);
    { the program headers themselves }
    B.Push32(6);
    B.Push32(4);
    B.Push64(64);
    B.Push64(64);
    B.Push64(64);
    B.Push64(DYN_HEADERS * 56);
    B.Push64(DYN_HEADERS * 56);
    B.Push64(8);
    { the loader's name }
    B.Push32(3);
    B.Push32(4);
    B.Push64(FInterpAddr);
    B.Push64(FInterpAddr);
    B.Push64(FInterpAddr);
    B.Push64(FInterp.Count);
    B.Push64(FInterp.Count);
    B.Push64(1);
    { read only: the headers, the loader's tables, the read-only data }
    B.Push32(1);
    B.Push32(4);
    B.Push64(0);
    B.Push64(0);
    B.Push64(0);
    B.Push64(RoHi);
    B.Push64(RoHi);
    B.Push64(FPage);
    { the code and the stubs }
    B.Push32(1);
    B.Push32(5);
    B.Push64(ExecLo);
    B.Push64(ExecLo);
    B.Push64(ExecLo);
    B.Push64(ExecHi - ExecLo);
    B.Push64(ExecHi - ExecLo);
    B.Push64(FPage);
    { written once, then protected }
    B.Push32(1);
    B.Push32(6);
    B.Push64(RelroLo);
    B.Push64(RelroLo);
    B.Push64(RelroLo);
    B.Push64(RelroHi - RelroLo);
    B.Push64(RelroHi - RelroLo);
    B.Push64(FPage);
    { the written data }
    B.Push32(1);
    B.Push32(6);
    if DataLo < DataMemHi then
    begin
      B.Push64(DataLo);
      B.Push64(DataLo);
      B.Push64(DataLo);
      B.Push64(DataFileHi - DataLo);
      B.Push64(DataMemHi - DataLo);
    end
    else
    begin
      B.Push64(RelroHi);
      B.Push64(RelroHi);
      B.Push64(RelroHi);
      B.Push64(0);
      B.Push64(0);
    end;
    B.Push64(FPage);
    { .dynamic }
    B.Push32(2);
    B.Push32(6);
    B.Push64(FDynAddr);
    B.Push64(FDynAddr);
    B.Push64(FDynAddr);
    B.Push64(FDynData.Count);
    B.Push64(FDynData.Count);
    B.Push64(8);
    { the thread image, of no size when the program has no thread variable }
    B.Push32(7);
    B.Push32(4);
    if FTlsSize > 0 then
    begin
      B.Push64(FTlsAddr);
      B.Push64(FTlsAddr);
      B.Push64(FTlsAddr);
      B.Push64(FTlsFile);
      B.Push64(FTlsSize);
      B.Push64(FTlsAlign);
    end
    else
    begin
      B.Zeros(40);
      B.Push64(8);
    end;
    { the stack is not to be run }
    B.Push32($6474E551);
    B.Push32(6);
    B.Zeros(40);
    B.Push64(16);
    { what is protected once the loader is done }
    B.Push32($6474E552);
    B.Push32(4);
    B.Push64(RelroLo);
    B.Push64(RelroLo);
    B.Push64(RelroLo);
    B.Push64(RelroHi - RelroLo);
    B.Push64(RelroHi - RelroLo);
    B.Push64(1);

    Top := RoHi;
    if ExecHi > Top then
      Top := ExecHi;
    if RelroHi > Top then
      Top := RelroHi;
    if DataFileHi > Top then
      Top := DataFileHi;
    if B.Count < Top then
      B.PadTo(Int(Top));
    { the file is the image: every part at its own address }
    B.PutAt(Int(FInterpAddr), FInterp);
    B.PutAt(Int(FHashAddr), FHash);
    B.PutAt(Int(FDynSymAddr), FDynSym);
    B.PutAt(Int(FDynStrAddr), FDynStr);
    B.PutAt(Int(FRelaDynAddr), FRelaDyn);
    B.PutAt(Int(FRelaPltAddr), FRelaPlt);
    B.PutAt(Int(FPltAddr), FPlt);
    B.PutAt(Int(FDynAddr), FDynData);
    B.PutAt(Int(FGotAddr), FGot);
    for I := 0 to FPlaced.Count - 1 do
    begin
      M := FPlaced.Get(I);
      if M.Typ <> SHT_NOBITS then
        B.PutAt(Int(M.Addr), M.Data);
    end;

    { headers for the linker's own sections too, after the others }
    N := 0;
    SetLength(LType, 12);
    SetLength(LFlags, 12);
    SetLength(LAddr, 12);
    SetLength(LSize, 12);
    SetLength(LLink, 12);
    SetLength(LInfo, 12);
    SetLength(LAlign, 12);
    SetLength(LEnt, 12);
    Base := 1 + FPlaced.Count;
    IdxDynSym := 0;
    IdxDynStr := 0;
    IdxGot := 0;
    for I := 0 to 8 do
    begin
      LLink[N] := 0;
      LInfo[N] := 0;
      case I of
        0:
          begin
            LName.Add('.interp');
            LType[N] := 1;
            LFlags[N] := SHF_ALLOC;
            LAddr[N] := FInterpAddr;
            LSize[N] := FInterp.Count;
            LAlign[N] := 1;
            LEnt[N] := 0;
          end;
        1:
          begin
            LName.Add('.hash');
            LType[N] := 5;
            LFlags[N] := SHF_ALLOC;
            LAddr[N] := FHashAddr;
            LSize[N] := FHash.Count;
            LAlign[N] := 8;
            LEnt[N] := 4;
          end;
        2:
          begin
            IdxDynSym := Base + N;
            LName.Add('.dynsym');
            LType[N] := 11;
            LFlags[N] := SHF_ALLOC;
            LAddr[N] := FDynSymAddr;
            LSize[N] := FDynSym.Count;
            LInfo[N] := 1;
            LAlign[N] := 8;
            LEnt[N] := 24;
          end;
        3:
          begin
            IdxDynStr := Base + N;
            LName.Add('.dynstr');
            LType[N] := SHT_STRTAB;
            LFlags[N] := SHF_ALLOC;
            LAddr[N] := FDynStrAddr;
            LSize[N] := FDynStr.Count;
            LAlign[N] := 1;
            LEnt[N] := 0;
          end;
        4:
          begin
            if FRelaDyn.Count = 0 then
              Continue;
            LName.Add('.rela.dyn');
            LType[N] := SHT_RELA;
            LFlags[N] := SHF_ALLOC;
            LAddr[N] := FRelaDynAddr;
            LSize[N] := FRelaDyn.Count;
            LAlign[N] := 8;
            LEnt[N] := 24;
          end;
        5:
          begin
            if FRelaPlt.Count = 0 then
              Continue;
            LName.Add('.rela.plt');
            LType[N] := SHT_RELA;
            LFlags[N] := SHF_ALLOC;
            LAddr[N] := FRelaPltAddr;
            LSize[N] := FRelaPlt.Count;
            LAlign[N] := 8;
            LEnt[N] := 24;
          end;
        6:
          begin
            if FPlt.Count = 0 then
              Continue;
            LName.Add('.plt');
            LType[N] := 1;
            LFlags[N] := SHF_ALLOC or SHF_EXEC;
            LAddr[N] := FPltAddr;
            LSize[N] := FPlt.Count;
            LAlign[N] := 16;
            LEnt[N] := 16;
          end;
        7:
          begin
            LName.Add('.dynamic');
            LType[N] := 6;
            LFlags[N] := SHF_ALLOC or SHF_WRITE;
            LAddr[N] := FDynAddr;
            LSize[N] := FDynData.Count;
            LAlign[N] := 8;
            LEnt[N] := 16;
          end;
        8:
          begin
            IdxGot := Base + N;
            LName.Add('.got');
            LType[N] := 1;
            LFlags[N] := SHF_ALLOC or SHF_WRITE;
            LAddr[N] := FGotAddr;
            LSize[N] := FGot.Count;
            LAlign[N] := 8;
            LEnt[N] := 8;
          end;
      end;
      N := N + 1;
    end;
    for I := 0 to N - 1 do
    begin
      if (LName.Strings[I] = '.hash') or (LName.Strings[I] = '.rela.dyn') then
        LLink[I] := IdxDynSym;
      if (LName.Strings[I] = '.dynsym') or (LName.Strings[I] = '.dynamic') then
        LLink[I] := IdxDynStr;
      if LName.Strings[I] = '.rela.plt' then
      begin
        LLink[I] := IdxDynSym;
        LFlags[I] := SHF_ALLOC or $40;
        LInfo[I] := IdxGot;
      end;
    end;

    SecNames.Push(0);
    SetLength(NameAt, FPlaced.Count + N);
    for I := 0 to FPlaced.Count - 1 do
    begin
      NameAt[I] := SecNames.Count;
      SecNames.Str(FPlaced.Get(I).Name);
      SecNames.Push(0);
    end;
    for I := 0 to N - 1 do
    begin
      NameAt[FPlaced.Count + I] := SecNames.Count;
      SecNames.Str(LName.Strings[I]);
      SecNames.Push(0);
    end;
    TabName := SecNames.Count;
    SecNames.Str('.symtab');
    SecNames.Push(0);
    NamesName := SecNames.Count;
    SecNames.Str('.strtab');
    SecNames.Push(0);
    SecNamesName := SecNames.Count;
    SecNames.Str('.shstrtab');
    SecNames.Push(0);

    FirstGlobal := SymbolTable(Tab, Names);
    B.PadTo(Int(AlignUp(B.Count, 8)));
    TabAt := B.Count;
    B.Buf(Tab);
    NamesAt := B.Count;
    B.Buf(Names);
    SecNamesAt := B.Count;
    B.Buf(SecNames);
    Count := FPlaced.Count + N + 4;
    B.PadTo(Int(AlignUp(B.Count, 8)));
    B.Patch64(40, B.Count);
    B.Patch16(60, Count);
    B.Patch16(62, Count - 1);

    B.Zeros(64);
    for I := 0 to FPlaced.Count - 1 do
    begin
      M := FPlaced.Get(I);
      B.Push32(NameAt[I]);
      B.Push32(M.Typ);
      B.Push64(M.Flags);
      B.Push64(M.Addr);
      if M.Typ = SHT_NOBITS then
        V := DataFileHi
      else
        V := M.Addr;
      B.Push64(V and $FFFFFFFF);
      B.Push64(M.Size);
      B.Push32(0);
      B.Push32(0);
      B.Push64(M.Align);
      B.Push64(0);
    end;
    for I := 0 to N - 1 do
    begin
      B.Push32(NameAt[FPlaced.Count + I]);
      B.Push32(LType[I]);
      B.Push64(LFlags[I]);
      B.Push64(LAddr[I]);
      B.Push64(LAddr[I]);
      B.Push64(LSize[I]);
      B.Push32(LLink[I]);
      B.Push32(LInfo[I]);
      B.Push64(LAlign[I]);
      B.Push64(LEnt[I]);
    end;
    B.Push32(TabName);
    B.Push32(SHT_SYMTAB);
    B.Push64(0);
    B.Push64(0);
    B.Push64(TabAt);
    B.Push64(Tab.Count);
    B.Push32(FPlaced.Count + N + 2);
    B.Push32(FirstGlobal);
    B.Push64(8);
    B.Push64(24);
    B.Push32(NamesName);
    B.Push32(SHT_STRTAB);
    B.Push64(0);
    B.Push64(0);
    B.Push64(NamesAt);
    B.Push64(Names.Count);
    B.Push32(0);
    B.Push32(0);
    B.Push64(1);
    B.Push64(0);
    B.Push32(SecNamesName);
    B.Push32(SHT_STRTAB);
    B.Push64(0);
    B.Push64(0);
    B.Push64(SecNamesAt);
    B.Push64(SecNames.Count);
    B.Push32(0);
    B.Push32(0);
    B.Push64(1);
    B.Push64(0);
    Result := B.AsString();
  finally
    SetLength(NameAt, 0);
    SetLength(LType, 0);
    SetLength(LFlags, 0);
    SetLength(LAddr, 0);
    SetLength(LSize, 0);
    SetLength(LLink, 0);
    SetLength(LInfo, 0);
    SetLength(LAlign, 0);
    SetLength(LEnt, 0);
    LName.Free();
    SecNames.Free();
    Names.Free();
    Tab.Free();
    B.Free();
  end;
end;

function TMirLinker.Link(const AEntry: string): string;
var
  At, I: Int;
begin
  if FDynamic then
  begin
    Externals();
    DynTables();
    LayoutDyn();
    Globals();
    Synthesized();
    Relocate();
    for I := 0 to FRelCount - 1 do
    begin
      FRelaDyn.Push64(FRelAt[I]);
      FRelaDyn.Push64(8);
      FRelaDyn.Push64(FRelVal[I]);
    end;
    if FRelCount > 0 then
      DynamicSection();
    if not FGlobal.TryGetValue(AEntry, At) then
      raise EMirLink.Create('entry symbol not found: ' + AEntry);
    if FGWeak[At] then
      raise EMirLink.Create('entry symbol not found: ' + AEntry);
    Result := DynImage(FGAddr[At]);
    Exit;
  end;
  Layout();
  Globals();
  Synthesized();
  Relocate();
  if not FGlobal.TryGetValue(AEntry, At) then
    raise EMirLink.Create('entry symbol not found: ' + AEntry);
  if FGWeak[At] then
    raise EMirLink.Create('entry symbol not found: ' + AEntry);
  Result := Image(FGAddr[At]);
end;

end.
