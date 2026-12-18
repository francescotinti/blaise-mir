{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.print;

{ Writes the IR's textual form (described in mir.instr). }

interface

uses
  Classes, SysUtils, mir.types, mir.instr;

function MirOperandText(AOperand: TMirOperand): string;
function MirInstrText(AInstr: TMirInstr): string;
function MirFunctionText(AFunc: TMirFunction): string;
function MirModuleText(AModule: TMirModule): string;

implementation

function MirOperandText(AOperand: TMirOperand): string;
begin
  if AOperand.IsReg then
    Result := '%' + IntToStr(AOperand.Reg)
  else
    Result := IntToStr(AOperand.Value);
end;

{ The address of a load or a store, whose register is argument AIndex when
  it starts from one. }
function MirAddressText(AInstr: TMirInstr; AIndex: Int): string;
begin
  case AInstr.Addr of
    makSlot: Result := '$' + AInstr.Sym;
    makSym: Result := '@' + AInstr.Sym;
  else
    Result := MirOperandText(AInstr.Arg(AIndex));
  end;
  if AInstr.Disp <> 0 then
    Result := Result + ', ' + IntToStr(AInstr.Disp);
end;

function TypedArgs(AInstr: TMirInstr; AFrom: Int): string;
var
  I: Int;
begin
  Result := '';
  for I := AFrom to AInstr.Args.Count - 1 do
  begin
    if I > AFrom then
      Result := Result + ', ';
    Result := Result + MirTypeName(AInstr.Arg(I).Typ) + ' ' +
      MirOperandText(AInstr.Arg(I));
  end;
end;

function MirInstrText(AInstr: TMirInstr): string;
var
  Head, T: string;
begin
  Head := '';
  if AInstr.Dest >= 0 then
    Head := '%' + IntToStr(AInstr.Dest) + ' = ';
  Head := Head + MirOpName(AInstr.Op);
  T := MirTypeName(AInstr.Typ);
  if AInstr.Op = moCopy then
    Result := Head + ' ' + T + ' ' + MirOperandText(AInstr.Arg(0))
  else if MirIsIntBinary(AInstr.Op) or MirIsFloatBinary(AInstr.Op) then
    Result := Head + ' ' + T + ' ' + MirOperandText(AInstr.Arg(0)) + ', ' +
      MirOperandText(AInstr.Arg(1))
  else if (AInstr.Op = moICmp) or (AInstr.Op = moFCmp) then
    Result := Head + ' ' + MirCondName(AInstr.Cond) + ' ' +
      MirTypeName(AInstr.Arg(0).Typ) + ' ' + MirOperandText(AInstr.Arg(0)) + ', ' +
      MirOperandText(AInstr.Arg(1))
  else if MirIsConversion(AInstr.Op) then
    Result := Head + ' ' + MirTypeName(AInstr.Arg(0).Typ) + ' ' +
      MirOperandText(AInstr.Arg(0)) + ' to ' + T
  else
    case AInstr.Op of
      moLoad:
        Result := Head + ' ' + T + ', ' + MirAddressText(AInstr, 0);
      moStore:
        Result := Head + ' ' + T + ' ' + MirOperandText(AInstr.Arg(0)) + ', ' +
          MirAddressText(AInstr, 1);
      moSlotAddr:
        begin
          Result := Head + ' $' + AInstr.Sym;
          if AInstr.Disp <> 0 then
            Result := Result + ', ' + IntToStr(AInstr.Disp);
        end;
      moSymAddr, moTlsAddr:
        begin
          Result := Head + ' @' + AInstr.Sym;
          if AInstr.Disp <> 0 then
            Result := Result + ', ' + IntToStr(AInstr.Disp);
        end;
      moFConst:
        Result := Head + ' ' + T + ' ' + AInstr.Sym;
      moCall:
        Result := Head + ' ' + T + ' @' + AInstr.Sym + '(' + TypedArgs(AInstr, 0) + ')';
      moCallInd:
        Result := Head + ' ' + T + ' ' + MirOperandText(AInstr.Arg(0)) +
          '(' + TypedArgs(AInstr, 1) + ')';
      moRetain, moRelease:
        Result := Head + ' ' + MirArcKindName(AInstr.ArcKind) + ' ' +
          MirOperandText(AInstr.Arg(0));
      moLine:
        Result := Head + ' ' + MirOperandText(AInstr.Arg(0));
      moBoundsCheck:
        Result := Head + ' ' + T + ' ' + MirOperandText(AInstr.Arg(0)) + ', ' +
          MirOperandText(AInstr.Arg(1));
      moBr:
        Result := Head + ' ' + AInstr.Target;
      moCondBr:
        Result := Head + ' ' + MirOperandText(AInstr.Arg(0)) + ', ' +
          AInstr.Target + ', ' + AInstr.ElseTarget;
      moTry:
        Result := Head + ' $' + AInstr.Sym + ', ' + AInstr.Target + ', ' + AInstr.ElseTarget;
      moRet:
        if AInstr.Args.Count = 0 then
          Result := Head + ' void'
        else
        begin
          Result := Head + ' ' + T + ' ' + MirOperandText(AInstr.Arg(0));
          if (AInstr.Args.Count = 2) and (AInstr.Arg(1).Typ <> AInstr.Typ) then
            Result := Result + ', ' + MirTypeName(AInstr.Arg(1).Typ) + ' ' + MirOperandText(AInstr.Arg(1))
          else if AInstr.Args.Count = 2 then
            Result := Result + ', ' + MirOperandText(AInstr.Arg(1));
        end;
      moCallHi:
        if AInstr.Typ = mtI64 then
          Result := Head
        else
          Result := Head + ' ' + T;
    else
      Result := Head;
    end;
end;

function MirFunctionText(AFunc: TMirFunction): string;
var
  L: TStringList;
  I, J: Int;
  S, Line: string;
  B: TMirBlock;
begin
  L := TStringList.Create();
  try
    S := 'func @' + AFunc.Name + '(';
    for I := 0 to AFunc.Params.Count - 1 do
    begin
      if I > 0 then
        S := S + ', ';
      S := S + '%' + IntToStr(TMirParam(AFunc.Params.Items[I]).Reg) + ': ' +
        MirTypeName(TMirParam(AFunc.Params.Items[I]).Typ);
    end;
    L.Add(S + '): ' + MirTypeName(AFunc.RetType) + ' {');
    for I := 0 to AFunc.Slots.Count - 1 do
    begin
      Line := '  slot $' + TMirSlot(AFunc.Slots.Items[I]).Name + ' ' +
        IntToStr(TMirSlot(AFunc.Slots.Items[I]).Size) + ' ' +
        IntToStr(TMirSlot(AFunc.Slots.Items[I]).Align);
      if TMirSlot(AFunc.Slots.Items[I]).Managed then
        Line := Line + ' managed ' + MirArcKindName(TMirSlot(AFunc.Slots.Items[I]).ArcKind);
      if TMirSlot(AFunc.Slots.Items[I]).Fields <> '' then
        Line := Line + ' fields ' + TMirSlot(AFunc.Slots.Items[I]).Fields;
      L.Add(Line);
    end;
    for I := 0 to AFunc.Blocks.Count - 1 do
    begin
      B := AFunc.Block(I);
      L.Add(B.Name + ':');
      for J := 0 to B.Instrs.Count - 1 do
        L.Add('  ' + MirInstrText(B.Instr(J)));
    end;
    L.Add('}');
    Result := L.Text;
  finally
    L.Free();
  end;
end;

function MirModuleText(AModule: TMirModule): string;
var
  I: Int;
begin
  Result := '';
  for I := 0 to AModule.Functions.Count - 1 do
  begin
    if I > 0 then
      Result := Result + LineEnding;
    Result := Result + MirFunctionText(AModule.Func(I));
  end;
end;

end.
