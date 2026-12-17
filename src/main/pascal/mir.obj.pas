{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.obj;

(* One relocatable object: sections, symbols and relocations, and the ELF
  file that holds them (x86-64, little endian).

  The file is laid out as upstream's writer lays it out (blaise.elfwriter),
  so that an object written here can be compared with upstream's byte for
  byte: the sections that were used, in a fixed order; a .rela section for
  each one that has relocations; an empty .note.GNU-stack; .symtab with the
  local symbols first; .strtab; .shstrtab; the section headers last. *)

interface

uses
  SysUtils, Generics.Collections;

type
  EMirObject = class(Exception);

  { the sections, in the order the file lists them }
  TObjSection = (osText, osData, osRodata, osBss, osTdata, osTbss, osOpdf,
    osInitArray, osUnwind, osImports);
  TObjBind = (obLocal, obGlobal, obWeak);
  TObjSymKind = (okNone, okFunc, okObject, okSection, okTls);
  TObjRelKind = (orAbs64, orAbs32, orPC32, orPLT32, orTpOff32);

  { bytes that grow }
  TObjBytes = class
  public
    Bytes: array of Byte;
    Count: Int;
    constructor Create;
    destructor Destroy; override;
    procedure Need(AMore: Int);
    procedure Push(AVal: Int64);
    procedure Push16(AVal: Int64);
    procedure Push32(AVal: Int64);
    procedure Push64(AVal: Int64);
    procedure Zeros(ACount: Int);
    procedure PadTo(ALen: Int);
    procedure Str(const AStr: string);
    procedure Buf(ASrc: TObjBytes);
    { over what is there, from AOffset on }
    procedure PutAt(AOffset: Int; ASrc: TObjBytes);
    procedure Patch16(AOffset: Int; AVal: Int64);
    procedure Patch32(AOffset: Int; AVal: Int64);
    procedure Patch64(AOffset: Int; AVal: Int64);
    procedure InsertAt(AOffset: Int; AVal: Int64);
    function AsString(): string;
  end;

  TObjReloc = record
    Offset: Int;
    Symbol: Int;
    Kind: TObjRelKind;
    Addend: Int64;
  end;

  { one section.  A section without file bytes (.bss, .tbss) has a size
    and no data. }
  TObjPart = class
  public
    Kind: TObjSection;
    Data: TObjBytes;
    Size: Int;
    Align: Int;
    Relocs: array of TObjReloc;
    RelocCount: Int;
    constructor Create(AKind: TObjSection);
    destructor Destroy; override;
    function NoBits(): Boolean;
    { where the next byte goes }
    function Offset(): Int;
    procedure AlignTo(AAlign: Int);
    procedure Skip(ACount: Int);
  end;

  TObjSym = record
    Name: string;
    Section: TObjSection;
    Value: Int;
    Bind: TObjBind;
    Kind: TObjSymKind;
    Extern: Boolean;
  end;

  TMirObject = class
  private
    FParts: array of TObjPart;
    FSyms: array of TObjSym;
    FSymCount: Int;
    FSymIndex: TDictionary<string, Int>;
    function NewSym(const ASym: TObjSym): Int;
  public
    constructor Create;
    destructor Destroy; override;
    { the section, made on first use: a section that was touched is in the
      file even when it stays empty }
    function Part(AKind: TObjSection): TObjPart;
    function Has(AKind: TObjSection): Boolean;
    { a name that is already there keeps its first definition }
    function Define(const AName: string; ASection: TObjSection; AValue: Int;
      ABind: TObjBind; AKind: TObjSymKind): Int;
    function Extern(const AName: string): Int;
    function Find(const AName: string): Int;
    procedure Reloc(ASection: TObjSection; AOffset, ASymbol: Int;
      AKind: TObjRelKind; AAddend: Int64);
    function SymbolCount(): Int;
    function ElfBytes(): string;
  end;

function ObjSectionName(AKind: TObjSection): string;

implementation

procedure _mo_memcpy(Dst, Src: Pointer; N: Int64); external name 'memcpy';
procedure _mo_memmove(Dst, Src: Pointer; N: Int64); external name 'memmove';

const
  SEC_LAST = 9;

function SectionAt(AIndex: Int): TObjSection;
begin
  case AIndex of
    0: Result := osText;
    1: Result := osData;
    2: Result := osRodata;
    3: Result := osBss;
    4: Result := osTdata;
    5: Result := osTbss;
    6: Result := osOpdf;
    7: Result := osInitArray;
    8: Result := osUnwind;
  else
    Result := osImports;
  end;
end;

function ObjSectionName(AKind: TObjSection): string;
begin
  case AKind of
    osText: Result := '.text';
    osData: Result := '.data';
    osRodata: Result := '.rodata';
    osBss: Result := '.bss';
    osTdata: Result := '.tdata';
    osTbss: Result := '.tbss';
    osOpdf: Result := '.opdf';
    osInitArray: Result := '.init_array';
    osUnwind: Result := 'blaise_unwind';
  else
    Result := '.blaise.imports';
  end;
end;

{ ---- TObjBytes ---- }

constructor TObjBytes.Create;
begin
  inherited Create();
  SetLength(Bytes, 0);
  Count := 0;
end;

destructor TObjBytes.Destroy;
begin
  SetLength(Bytes, 0);
  inherited Destroy();
end;

procedure TObjBytes.Need(AMore: Int);
var
  Cap: Int;
begin
  if Count + AMore <= Length(Bytes) then
    Exit;
  Cap := Length(Bytes);
  if Cap < 4096 then
    Cap := 4096;
  while Count + AMore > Cap do
    Cap := Cap * 2;
  SetLength(Bytes, Cap);
end;

procedure TObjBytes.Push(AVal: Int64);
begin
  if Count >= Length(Bytes) then
    Need(1);
  Bytes[Count] := Int(AVal and $FF);
  Count := Count + 1;
end;

procedure TObjBytes.Push16(AVal: Int64);
begin
  Push(AVal);
  Push(AVal shr 8);
end;

procedure TObjBytes.Push32(AVal: Int64);
begin
  Need(4);
  Bytes[Count] := Int(AVal and $FF);
  Bytes[Count + 1] := Int((AVal shr 8) and $FF);
  Bytes[Count + 2] := Int((AVal shr 16) and $FF);
  Bytes[Count + 3] := Int((AVal shr 24) and $FF);
  Count := Count + 4;
end;

procedure TObjBytes.Push64(AVal: Int64);
begin
  Push32(AVal and $FFFFFFFF);
  Push32((AVal shr 32) and $FFFFFFFF);
end;

procedure TObjBytes.Zeros(ACount: Int);
var
  I: Int;
begin
  if ACount <= 0 then
    Exit;
  Need(ACount);
  for I := 0 to ACount - 1 do
    Bytes[Count + I] := 0;
  Count := Count + ACount;
end;

procedure TObjBytes.PadTo(ALen: Int);
begin
  if ALen > Count then
    Zeros(ALen - Count);
end;

procedure TObjBytes.Str(const AStr: string);
var
  N: Int;
begin
  N := Length(AStr);
  if N = 0 then
    Exit;
  Need(N);
  _mo_memcpy(@Bytes[Count], PChar(AStr), N);
  Count := Count + N;
end;

procedure TObjBytes.Buf(ASrc: TObjBytes);
begin
  if ASrc.Count = 0 then
    Exit;
  Need(ASrc.Count);
  _mo_memcpy(@Bytes[Count], @ASrc.Bytes[0], ASrc.Count);
  Count := Count + ASrc.Count;
end;

procedure TObjBytes.PutAt(AOffset: Int; ASrc: TObjBytes);
begin
  if ASrc.Count = 0 then
    Exit;
  if (AOffset < 0) or (AOffset + ASrc.Count > Count) then
    raise EMirObject.Create('bytes placed outside the image');
  _mo_memcpy(@Bytes[AOffset], @ASrc.Bytes[0], ASrc.Count);
end;

procedure TObjBytes.Patch16(AOffset: Int; AVal: Int64);
begin
  if (AOffset < 0) or (AOffset + 2 > Count) then
    raise EMirObject.Create('patch outside the section');
  Bytes[AOffset] := Int(AVal and $FF);
  Bytes[AOffset + 1] := Int((AVal shr 8) and $FF);
end;

procedure TObjBytes.Patch64(AOffset: Int; AVal: Int64);
begin
  Patch32(AOffset, AVal and $FFFFFFFF);
  Patch32(AOffset + 4, (AVal shr 32) and $FFFFFFFF);
end;

procedure TObjBytes.Patch32(AOffset: Int; AVal: Int64);
begin
  if (AOffset < 0) or (AOffset + 4 > Count) then
    raise EMirObject.Create('patch outside the section');
  Bytes[AOffset] := Int(AVal and $FF);
  Bytes[AOffset + 1] := Int((AVal shr 8) and $FF);
  Bytes[AOffset + 2] := Int((AVal shr 16) and $FF);
  Bytes[AOffset + 3] := Int((AVal shr 24) and $FF);
end;

procedure TObjBytes.InsertAt(AOffset: Int; AVal: Int64);
begin
  if (AOffset < 0) or (AOffset > Count) then
    raise EMirObject.Create('insertion outside the section');
  Need(1);
  if AOffset < Count then
    _mo_memmove(@Bytes[AOffset + 1], @Bytes[AOffset], Count - AOffset);
  Bytes[AOffset] := Int(AVal and $FF);
  Count := Count + 1;
end;

function TObjBytes.AsString(): string;
begin
  SetLength(Result, Count);
  if Count > 0 then
    _mo_memcpy(PChar(Result), @Bytes[0], Count);
end;

{ ---- TObjPart ---- }

constructor TObjPart.Create(AKind: TObjSection);
begin
  inherited Create();
  Kind := AKind;
  Data := TObjBytes.Create();
  Size := 0;
  Align := 1;
  SetLength(Relocs, 0);
  RelocCount := 0;
end;

destructor TObjPart.Destroy;
begin
  Data.Free();
  SetLength(Relocs, 0);
  inherited Destroy();
end;

function TObjPart.NoBits(): Boolean;
begin
  Result := (Kind = osBss) or (Kind = osTbss);
end;

function TObjPart.Offset(): Int;
begin
  if NoBits() then
    Result := Size
  else
    Result := Data.Count;
end;

procedure TObjPart.AlignTo(AAlign: Int);
var
  At, Rest: Int;
begin
  if AAlign > Align then
    Align := AAlign;
  if AAlign <= 1 then
    Exit;
  At := Offset();
  Rest := At mod AAlign;
  if Rest = 0 then
    Exit;
  Skip(AAlign - Rest);
end;

procedure TObjPart.Skip(ACount: Int);
begin
  if ACount <= 0 then
    Exit;
  if NoBits() then
    Size := Size + ACount
  else
    Data.Zeros(ACount);
end;

{ ---- TMirObject ---- }

constructor TMirObject.Create;
var
  I: Int;
begin
  inherited Create();
  SetLength(FParts, SEC_LAST + 1);
  for I := 0 to SEC_LAST do
    FParts[I] := nil;
  SetLength(FSyms, 0);
  FSymCount := 0;
  FSymIndex := TDictionary<string, Int>.Create();
end;

destructor TMirObject.Destroy;
var
  I: Int;
begin
  for I := 0 to SEC_LAST do
    if FParts[I] <> nil then
      FParts[I].Free();
  SetLength(FParts, 0);
  SetLength(FSyms, 0);
  FSymIndex.Free();
  inherited Destroy();
end;

function TMirObject.Part(AKind: TObjSection): TObjPart;
begin
  if FParts[Ord(AKind)] = nil then
    FParts[Ord(AKind)] := TObjPart.Create(AKind);
  Result := FParts[Ord(AKind)];
end;

function TMirObject.Has(AKind: TObjSection): Boolean;
begin
  Result := FParts[Ord(AKind)] <> nil;
end;

function TMirObject.NewSym(const ASym: TObjSym): Int;
begin
  if FSymCount = Length(FSyms) then
    SetLength(FSyms, FSymCount * 2 + 64);
  Result := FSymCount;
  FSyms[Result] := ASym;
  FSymCount := FSymCount + 1;
  FSymIndex.Add(ASym.Name, Result);
end;

function TMirObject.Define(const AName: string; ASection: TObjSection;
  AValue: Int; ABind: TObjBind; AKind: TObjSymKind): Int;
var
  S: TObjSym;
  At: Int;
begin
  if FSymIndex.TryGetValue(AName, At) then
  begin
    Result := At;
    Exit;
  end;
  S.Name := AName;
  S.Section := ASection;
  S.Value := AValue;
  S.Bind := ABind;
  S.Kind := AKind;
  S.Extern := False;
  Result := NewSym(S);
end;

function TMirObject.Extern(const AName: string): Int;
var
  S: TObjSym;
  At: Int;
begin
  if FSymIndex.TryGetValue(AName, At) then
  begin
    Result := At;
    Exit;
  end;
  S.Name := AName;
  S.Section := osText;
  S.Value := 0;
  S.Bind := obGlobal;
  S.Kind := okNone;
  S.Extern := True;
  Result := NewSym(S);
end;

function TMirObject.Find(const AName: string): Int;
var
  At: Int;
begin
  if FSymIndex.TryGetValue(AName, At) then
    Result := At
  else
    Result := -1;
end;

function TMirObject.SymbolCount(): Int;
begin
  Result := FSymCount;
end;

procedure TMirObject.Reloc(ASection: TObjSection; AOffset, ASymbol: Int;
  AKind: TObjRelKind; AAddend: Int64);
var
  P: TObjPart;
  R: TObjReloc;
begin
  P := Part(ASection);
  if P.RelocCount = Length(P.Relocs) then
    SetLength(P.Relocs, P.RelocCount * 2 + 64);
  R.Offset := AOffset;
  R.Symbol := ASymbol;
  R.Kind := AKind;
  R.Addend := AAddend;
  P.Relocs[P.RelocCount] := R;
  P.RelocCount := P.RelocCount + 1;
end;

{ ---- the ELF file ---- }

function AlignUp(AVal: Int64; AAlign: Int64): Int64;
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

function AddName(ATab: TObjBytes; const AName: string): Int;
begin
  if AName = '' then
  begin
    Result := 0;
    Exit;
  end;
  Result := ATab.Count;
  ATab.Str(AName);
  ATab.Push(0);
end;

procedure Header(ABuf: TObjBytes; AName, AType: Int; AFlags, AOffset,
  ASize: Int64; ALink, AInfo: Int; AAlign, AEntry: Int64);
begin
  ABuf.Push32(AName);
  ABuf.Push32(AType);
  ABuf.Push64(AFlags);
  ABuf.Push64(0);
  ABuf.Push64(AOffset);
  ABuf.Push64(ASize);
  ABuf.Push32(ALink);
  ABuf.Push32(AInfo);
  ABuf.Push64(AAlign);
  ABuf.Push64(AEntry);
end;

function RelType(AKind: TObjRelKind): Int;
begin
  case AKind of
    orAbs64: Result := 1;
    orPC32: Result := 2;
    orPLT32: Result := 4;
    orAbs32: Result := 10;
  else
    Result := 23;
  end;
end;

function SymInfo(const ASym: TObjSym): Int;
var
  B, K: Int;
begin
  case ASym.Bind of
    obGlobal: B := 1;
    obWeak: B := 2;
  else
    B := 0;
  end;
  case ASym.Kind of
    okObject: K := 1;
    okFunc: K := 2;
    okSection: K := 3;
    okTls: K := 6;
  else
    K := 0;
  end;
  Result := (B shl 4) or K;
end;

function TMirObject.ElfBytes(): string;
var
  Index: array[0..SEC_LAST] of Int;      { section header index, 0 when absent }
  RelIndex: array[0..SEC_LAST] of Int;
  NameAt, RelNameAt: array[0..SEC_LAST] of Int;
  FileAt, RelAt: array[0..SEC_LAST] of Int64;
  Sections, RelSections: Int;
  NoteIdx, SymtabIdx, StrtabIdx, ShstrIdx: Int;
  NoteName, SymtabName, StrtabName, ShstrName: Int;
  Names, SecNames, Symtab, Rela, Res, Heads: TObjBytes;
  Sym: TObjSym;
  Rel: TObjReloc;
  IsLocal: Boolean;
  Order: array of Int;                    { new index of each symbol }
  Locals, I, J, Pass, At: Int;
  Cur, NoteAt, SymtabAt, StrtabAt, ShstrAt, HeadAt, Flags: Int64;
  P: TObjPart;
  Typ, Shndx: Int;
begin
  Sections := 0;
  for I := 0 to SEC_LAST do
    if FParts[I] <> nil then
    begin
      Sections := Sections + 1;
      Index[I] := Sections;
    end
    else
      Index[I] := 0;
  RelSections := 0;
  for I := 0 to SEC_LAST do
    if (FParts[I] <> nil) and (FParts[I].RelocCount > 0) then
    begin
      RelSections := RelSections + 1;
      RelIndex[I] := Sections + RelSections;
    end
    else
      RelIndex[I] := 0;
  NoteIdx := Sections + RelSections + 1;
  SymtabIdx := NoteIdx + 1;
  StrtabIdx := SymtabIdx + 1;
  ShstrIdx := StrtabIdx + 1;

  Names := TObjBytes.Create();
  SecNames := TObjBytes.Create();
  Symtab := TObjBytes.Create();
  Rela := TObjBytes.Create();
  Res := TObjBytes.Create();
  Heads := TObjBytes.Create();
  try
    Names.Push(0);
    SecNames.Push(0);
    for I := 0 to SEC_LAST do
    begin
      NameAt[I] := 0;
      RelNameAt[I] := 0;
      if FParts[I] <> nil then
        NameAt[I] := AddName(SecNames, ObjSectionName(SectionAt(I)));
      if RelIndex[I] > 0 then
        RelNameAt[I] := AddName(SecNames, '.rela' + ObjSectionName(SectionAt(I)));
    end;
    NoteName := AddName(SecNames, '.note.GNU-stack');
    SymtabName := AddName(SecNames, '.symtab');
    StrtabName := AddName(SecNames, '.strtab');
    ShstrName := AddName(SecNames, '.shstrtab');

    { the symbol table: the null symbol, the local ones, the others }
    SetLength(Order, FSymCount);
    Symtab.Zeros(24);
    At := 0;
    Locals := 0;
    for Pass := 0 to 1 do
      for I := 0 to FSymCount - 1 do
      begin
        Sym := FSyms[I];
        IsLocal := Sym.Bind = obLocal;
        if IsLocal and (Pass = 1) then
          Continue;
        if (not IsLocal) and (Pass = 0) then
          Continue;
        At := At + 1;
        Order[I] := At;
        if Pass = 0 then
          Locals := Locals + 1;
        if Sym.Extern then
          Shndx := 0
        else
          Shndx := Index[Ord(Sym.Section)];
        Symtab.Push32(AddName(Names, Sym.Name));
        Symtab.Push(SymInfo(Sym));
        Symtab.Push(0);
        Symtab.Push16(Shndx);
        Symtab.Push64(Sym.Value);
        Symtab.Push64(0);
      end;

    { where everything goes }
    Cur := 64;
    for I := 0 to SEC_LAST do
    begin
      FileAt[I] := 0;
      if FParts[I] = nil then
        Continue;
      P := FParts[I];
      if P.Align > 1 then
        Cur := AlignUp(Cur, P.Align);
      FileAt[I] := Cur;
      if not P.NoBits() then
        Cur := Cur + P.Data.Count;
    end;
    for I := 0 to SEC_LAST do
    begin
      RelAt[I] := 0;
      if RelIndex[I] = 0 then
        Continue;
      Cur := AlignUp(Cur, 8);
      RelAt[I] := Cur;
      Cur := Cur + Int64(FParts[I].RelocCount) * 24;
    end;
    NoteAt := Cur;
    Cur := AlignUp(Cur, 8);
    SymtabAt := Cur;
    Cur := Cur + Symtab.Count;
    StrtabAt := Cur;
    Cur := Cur + Names.Count;
    ShstrAt := Cur;
    Cur := Cur + SecNames.Count;
    HeadAt := AlignUp(Cur, 8);

    { the file header }
    Res.Push($7F);
    Res.Push($45);
    Res.Push($4C);
    Res.Push($46);
    Res.Push(2);
    Res.Push(1);
    Res.Push(1);
    Res.Push(0);
    Res.Zeros(8);
    Res.Push16(1);
    Res.Push16(62);
    Res.Push32(1);
    Res.Push64(0);
    Res.Push64(0);
    Res.Push64(HeadAt);
    Res.Push32(0);
    Res.Push16(64);
    Res.Push16(0);
    Res.Push16(0);
    Res.Push16(64);
    Res.Push16(ShstrIdx + 1);
    Res.Push16(ShstrIdx);

    for I := 0 to SEC_LAST do
      if (FParts[I] <> nil) and not FParts[I].NoBits() then
      begin
        Res.PadTo(Int(FileAt[I]));
        Res.Buf(FParts[I].Data);
      end;
    for I := 0 to SEC_LAST do
      if RelIndex[I] > 0 then
      begin
        Res.PadTo(Int(RelAt[I]));
        P := FParts[I];
        Rela.Count := 0;
        for J := 0 to P.RelocCount - 1 do
        begin
          Rel := P.Relocs[J];
          Rela.Push64(Rel.Offset);
          Rela.Push64((Int64(Order[Rel.Symbol]) shl 32) or Int64(RelType(Rel.Kind)));
          Rela.Push64(Rel.Addend);
        end;
        Res.Buf(Rela);
      end;
    Res.PadTo(Int(SymtabAt));
    Res.Buf(Symtab);
    Res.PadTo(Int(StrtabAt));
    Res.Buf(Names);
    Res.PadTo(Int(ShstrAt));
    Res.Buf(SecNames);
    Res.PadTo(Int(HeadAt));

    { the section headers }
    Heads.Zeros(64);
    for I := 0 to SEC_LAST do
    begin
      if FParts[I] = nil then
        Continue;
      P := FParts[I];
      Typ := 1;
      case SectionAt(I) of
        osText: Flags := 6;
        osRodata: Flags := 2;
        osBss:
          begin
            Flags := 3;
            Typ := 8;
          end;
        osTdata: Flags := $403;
        osTbss:
          begin
            Flags := $403;
            Typ := 8;
          end;
        osInitArray:
          begin
            Flags := 3;
            Typ := 14;
          end;
        osImports: Flags := 0;
      else
        Flags := 3;
      end;
      if P.NoBits() then
        Header(Heads, NameAt[I], Typ, Flags, FileAt[I], P.Size, 0, 0, P.Align, 0)
      else
        Header(Heads, NameAt[I], Typ, Flags, FileAt[I], P.Data.Count, 0, 0, P.Align, 0);
    end;
    for I := 0 to SEC_LAST do
      if RelIndex[I] > 0 then
        Header(Heads, RelNameAt[I], 4, 0, RelAt[I],
          Int64(FParts[I].RelocCount) * 24, SymtabIdx, Index[I], 8, 24);
    Header(Heads, NoteName, 1, 0, NoteAt, 0, 0, 0, 1, 0);
    Header(Heads, SymtabName, 2, 0, SymtabAt, Symtab.Count, StrtabIdx,
      Locals + 1, 8, 24);
    Header(Heads, StrtabName, 3, 0, StrtabAt, Names.Count, 0, 0, 1, 0);
    Header(Heads, ShstrName, 3, 0, ShstrAt, SecNames.Count, 0, 0, 1, 0);
    Res.Buf(Heads);
    Result := Res.AsString();
  finally
    SetLength(Order, 0);
    Heads.Free();
    Res.Free();
    Rela.Free();
    Symtab.Free();
    SecNames.Free();
    Names.Free();
  end;
end;

end.
