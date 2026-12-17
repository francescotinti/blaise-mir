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
  defines cannot be linked here: Unresolved names them, and the caller
  falls back to a link against the C library. *)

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
begin
  FObjects.Add(AObj);
  Merge(AObj);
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

procedure TMirLinker.Layout();
var
  I, At: Int;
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
  { the thread image, then its zero-filled tail: the block runs from the
    start of the one to the end of the other, rounded up to its alignment }
  if FByName.TryGetValue('.tdata', At) then
  begin
    M := FOut.Get(At);
    Place(M, Addr);
    FTlsAddr := M.Addr;
    FTlsFile := M.Size;
    FTlsSize := M.Size;
    if M.Align > FTlsAlign then
      FTlsAlign := M.Align;
  end;
  if FByName.TryGetValue('.tbss', At) then
  begin
    M := FOut.Get(At);
    Place(M, Addr);
    if FTlsAddr = 0 then
      FTlsAddr := M.Addr;
    FTlsSize := M.Addr + M.Size - FTlsAddr;
    if M.Align > FTlsAlign then
      FTlsAlign := M.Align;
  end;
  FTlsSize := AlignUp(FTlsSize, FTlsAlign);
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
          M.Data.Patch64(At, AddrOf(Obj, R.Sym) + R.Addend);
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

function TMirLinker.Link(const AEntry: string): string;
var
  At: Int;
begin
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
