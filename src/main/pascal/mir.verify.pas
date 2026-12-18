{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.verify;

{ Checks that a function is well formed before anything consumes it:

    * every block is non-empty and ends in its only terminator;
    * branch targets and slots exist, block names are unique;
    * a register has one type, and each use is at that type;
    * each instruction has the operands and types its opcode requires;
    * on every path, a register is assigned before it is used.

  Each problem is one line, 'func @Name, block b: message'.  The path check
  runs only when the others found nothing, since it relies on them. }

interface

uses
  Classes, SysUtils, contnrs, mir.types, mir.instr;

procedure MirVerifyFunction(AFunc: TMirFunction; AErrors: TStringList);
{ The caller owns the result; it is empty when the module is well formed. }
function MirVerifyModule(AModule: TMirModule): TStringList;

implementation

type
  TVerifier = class
  private
    FFunc: TMirFunction;
    FErrors: TStringList;
    FBlockName: string;
    FDefType: array of Int;     { per register: Ord(type), or -1 }
    procedure Err(const AMsg: string);
    procedure NoteDef(AReg: Int; ATyp: TMirType);
    procedure CheckUse(AOperand: TMirOperand; AExpected: TMirType);
    function ArgCount(AInstr: TMirInstr; ACount: Int): Boolean;
    procedure NeedDest(AInstr: TMirInstr; ANeeded: Boolean);
    procedure CheckConversion(AInstr: TMirInstr);
    procedure CheckInstr(AInstr: TMirInstr);
    procedure CheckManagedSlots;
    procedure CheckBlocks;
    procedure CheckPaths;
  public
    constructor Create(AFunc: TMirFunction; AErrors: TStringList);
    procedure Run;
  end;

constructor TVerifier.Create(AFunc: TMirFunction; AErrors: TStringList);
begin
  FFunc := AFunc;
  FErrors := AErrors;
  FBlockName := '';
end;

procedure TVerifier.Err(const AMsg: string);
var
  Where: string;
begin
  Where := 'func @' + FFunc.Name;
  if FBlockName <> '' then
    Where := Where + ', block ' + FBlockName;
  FErrors.Add(Where + ': ' + AMsg);
end;

procedure TVerifier.NoteDef(AReg: Int; ATyp: TMirType);
begin
  if (AReg < 0) or (AReg >= FFunc.RegCount) then
  begin
    Err('register %' + IntToStr(AReg) + ' is outside the function''s ' +
      IntToStr(FFunc.RegCount) + ' registers');
    Exit;
  end;
  if ATyp = mtVoid then
    Err('register %' + IntToStr(AReg) + ' is assigned a void value')
  else if FDefType[AReg] < 0 then
    FDefType[AReg] := Ord(ATyp)
  else if FDefType[AReg] <> Ord(ATyp) then
    Err('register %' + IntToStr(AReg) + ' is assigned both ' +
      MirTypeName(TMirType(FDefType[AReg])) + ' and ' + MirTypeName(ATyp));
end;

procedure TVerifier.CheckUse(AOperand: TMirOperand; AExpected: TMirType);
begin
  if AOperand.Typ <> AExpected then
    Err('operand is ' + MirTypeName(AOperand.Typ) + ' where ' +
      MirTypeName(AExpected) + ' is required');
  if not AOperand.IsReg then
    Exit;
  if (AOperand.Reg < 0) or (AOperand.Reg >= FFunc.RegCount) then
    Err('register %' + IntToStr(AOperand.Reg) + ' is outside the function''s ' +
      IntToStr(FFunc.RegCount) + ' registers')
  else if FDefType[AOperand.Reg] < 0 then
    Err('register %' + IntToStr(AOperand.Reg) + ' is used but never assigned')
  else if FDefType[AOperand.Reg] <> Ord(AOperand.Typ) then
    Err('register %' + IntToStr(AOperand.Reg) + ' is ' +
      MirTypeName(TMirType(FDefType[AOperand.Reg])) + ' but is used as ' +
      MirTypeName(AOperand.Typ));
end;

function TVerifier.ArgCount(AInstr: TMirInstr; ACount: Int): Boolean;
begin
  Result := AInstr.Args.Count = ACount;
  if not Result then
    Err(MirOpName(AInstr.Op) + ' takes ' + IntToStr(ACount) + ' operand(s), not ' +
      IntToStr(AInstr.Args.Count));
end;

procedure TVerifier.NeedDest(AInstr: TMirInstr; ANeeded: Boolean);
begin
  if ANeeded and (AInstr.Dest < 0) then
    Err(MirOpName(AInstr.Op) + ' must assign a register')
  else if (not ANeeded) and (AInstr.Dest >= 0) then
    Err(MirOpName(AInstr.Op) + ' assigns no register');
end;

procedure TVerifier.CheckConversion(AInstr: TMirInstr);
var
  S, D: TMirType;
  Ok: Boolean;
begin
  S := AInstr.Arg(0).Typ;
  D := AInstr.Typ;
  case AInstr.Op of
    moSExt, moZExt:
      Ok := MirIsInt(S) and MirIsInt(D) and (MirTypeSize(D) > MirTypeSize(S));
    moTrunc:
      Ok := MirIsInt(S) and MirIsInt(D) and (MirTypeSize(D) < MirTypeSize(S));
    moSIToFP:
      Ok := MirIsInt(S) and MirIsFloat(D);
    moFPToSI, moFPRound:
      Ok := MirIsFloat(S) and MirIsInt(D);
    moFPExt:
      Ok := (S = mtF32) and (D = mtF64);
    moFPTrunc:
      Ok := (S = mtF64) and (D = mtF32);
    moFSqrt:
      Ok := (S = mtF64) and (D = mtF64);
  else
    Ok := (S <> D) and (S <> mtVoid) and (D <> mtVoid) and
      (MirTypeSize(S) = MirTypeSize(D));
  end;
  if not Ok then
    Err(MirOpName(AInstr.Op) + ' cannot convert ' + MirTypeName(S) + ' to ' +
      MirTypeName(D));
  CheckUse(AInstr.Arg(0), S);
end;

procedure TVerifier.CheckInstr(AInstr: TMirInstr);
var
  I: Int;
  T: TMirType;
  Found: Boolean;
begin
  T := AInstr.Typ;
  if AInstr.Op = moCopy then
  begin
    NeedDest(AInstr, True);
    if ArgCount(AInstr, 1) then
      CheckUse(AInstr.Arg(0), T);
  end
  else if MirIsIntBinary(AInstr.Op) or MirIsFloatBinary(AInstr.Op) then
  begin
    NeedDest(AInstr, True);
    { add and sub also move an address }
    if MirIsIntBinary(AInstr.Op) and (not MirIsInt(T)) and
       not ((T = mtPtr) and ((AInstr.Op = moAdd) or (AInstr.Op = moSub))) then
      Err(MirOpName(AInstr.Op) + ' works on integers, not ' + MirTypeName(T));
    if MirIsFloatBinary(AInstr.Op) and (not MirIsFloat(T)) then
      Err(MirOpName(AInstr.Op) + ' works on floats, not ' + MirTypeName(T));
    if ArgCount(AInstr, 2) then
    begin
      CheckUse(AInstr.Arg(0), T);
      CheckUse(AInstr.Arg(1), T);
    end;
  end
  else if (AInstr.Op = moICmp) or (AInstr.Op = moFCmp) then
  begin
    NeedDest(AInstr, True);
    if T <> mtI8 then
      Err(MirOpName(AInstr.Op) + ' yields i8, not ' + MirTypeName(T));
    if ArgCount(AInstr, 2) then
    begin
      T := AInstr.Arg(0).Typ;
      if (AInstr.Op = moICmp) and (not MirIsInt(T)) and (T <> mtPtr) then
        Err('icmp compares integers or pointers, not ' + MirTypeName(T));
      if (AInstr.Op = moFCmp) and (not MirIsFloat(T)) then
        Err('fcmp compares floats, not ' + MirTypeName(T));
      if (AInstr.Op = moFCmp) and (Ord(AInstr.Cond) > Ord(mcSGe)) then
        Err('fcmp has no unsigned conditions');
      CheckUse(AInstr.Arg(0), T);
      CheckUse(AInstr.Arg(1), T);
    end;
  end
  else if MirIsConversion(AInstr.Op) then
  begin
    NeedDest(AInstr, True);
    if ArgCount(AInstr, 1) then
      CheckConversion(AInstr);
  end
  else
    case AInstr.Op of
      moLoad:
        begin
          NeedDest(AInstr, True);
          if AInstr.Addr = makReg then
          begin
            if ArgCount(AInstr, 1) then
              CheckUse(AInstr.Arg(0), mtPtr);
          end
          else
          begin
            if ArgCount(AInstr, 0) and (AInstr.Addr = makSlot) and
               (FFunc.FindSlot(AInstr.Sym) = nil) then
              Err('no slot named $' + AInstr.Sym);
          end;
        end;
      moStore:
        begin
          NeedDest(AInstr, False);
          if T = mtVoid then
            Err('store of a void value');
          if AInstr.Addr <> makReg then
          begin
            if ArgCount(AInstr, 1) then
              CheckUse(AInstr.Arg(0), T);
            if (AInstr.Addr = makSlot) and (FFunc.FindSlot(AInstr.Sym) = nil) then
              Err('no slot named $' + AInstr.Sym);
          end
          else if ArgCount(AInstr, 2) then
          begin
            CheckUse(AInstr.Arg(0), T);
            CheckUse(AInstr.Arg(1), mtPtr);
          end;
        end;
      moSlotAddr:
        begin
          NeedDest(AInstr, True);
          if T <> mtPtr then
            Err('slotaddr yields ptr');
          if FFunc.FindSlot(AInstr.Sym) = nil then
            Err('no slot named $' + AInstr.Sym);
        end;
      moFConst:
        begin
          NeedDest(AInstr, True);
          if T <> mtF64 then
            Err('fconst yields f64');
          if AInstr.Sym = '' then
            Err('fconst gives no number');
        end;
      moSymAddr, moTlsAddr:
        begin
          NeedDest(AInstr, True);
          if T <> mtPtr then
            Err('symaddr yields ptr');
          if AInstr.Sym = '' then
            Err('symaddr names no symbol');
        end;
      moCall, moCallInd:
        begin
          NeedDest(AInstr, T <> mtVoid);
          I := 0;
          if AInstr.Op = moCall then
          begin
            if AInstr.Sym = '' then
              Err('call names no routine');
          end
          else if AInstr.Args.Count = 0 then
            Err('calli has no callee')
          else
          begin
            CheckUse(AInstr.Arg(0), mtPtr);
            I := 1;
          end;
          while I < AInstr.Args.Count do
          begin
            if AInstr.Arg(I).Typ = mtVoid then
              Err('void argument');
            CheckUse(AInstr.Arg(I), AInstr.Arg(I).Typ);
            Inc(I);
          end;
        end;
      moRetain, moRelease:
        begin
          NeedDest(AInstr, False);
          if ArgCount(AInstr, 1) then
            CheckUse(AInstr.Arg(0), mtPtr);
        end;
      moLine:
        begin
          NeedDest(AInstr, False);
          if ArgCount(AInstr, 1) and AInstr.Arg(0).IsReg then
            Err('line takes a line number');
        end;
      moBoundsCheck:
        begin
          NeedDest(AInstr, False);
          if not MirIsInt(T) then
            Err('boundscheck works on integers, not ' + MirTypeName(T));
          if ArgCount(AInstr, 2) then
          begin
            CheckUse(AInstr.Arg(0), T);
            CheckUse(AInstr.Arg(1), T);
          end;
        end;
      moBr:
        begin
          NeedDest(AInstr, False);
          if FFunc.FindBlock(AInstr.Target) = nil then
            Err('br to unknown block ' + AInstr.Target);
        end;
      moCondBr:
        begin
          NeedDest(AInstr, False);
          if ArgCount(AInstr, 1) then
            CheckUse(AInstr.Arg(0), mtI8);
          if FFunc.FindBlock(AInstr.Target) = nil then
            Err('condbr to unknown block ' + AInstr.Target);
          if FFunc.FindBlock(AInstr.ElseTarget) = nil then
            Err('condbr to unknown block ' + AInstr.ElseTarget);
        end;
      moTry:
        begin
          NeedDest(AInstr, False);
          Found := False;
          for I := 0 to FFunc.Slots.Count - 1 do
            if TMirSlot(FFunc.Slots.Items[I]).Name = AInstr.Sym then
            begin
              Found := True;
              if TMirSlot(FFunc.Slots.Items[I]).Managed or
                 (TMirSlot(FFunc.Slots.Items[I]).Size < 512) or
                 (TMirSlot(FFunc.Slots.Items[I]).Align <> 16) then
                Err('try needs an unmanaged slot of 512 bytes aligned to 16, not $' + AInstr.Sym);
            end;
          if not Found then
            Err('try with unknown slot $' + AInstr.Sym);
          if FFunc.FindBlock(AInstr.Target) = nil then
            Err('try with unknown block ' + AInstr.Target);
          if FFunc.FindBlock(AInstr.ElseTarget) = nil then
            Err('try with unknown block ' + AInstr.ElseTarget);
        end;
      moRet:
        begin
          NeedDest(AInstr, False);
          if T <> FFunc.RetType then
            Err('ret ' + MirTypeName(T) + ' in a function returning ' +
              MirTypeName(FFunc.RetType))
          else if T = mtVoid then
            ArgCount(AInstr, 0)
          else if (T in [mtI64, mtF64]) and (AInstr.Args.Count = 2) then
          begin
            { a result of two words, in two registers: each an integer or
              a float }
            CheckUse(AInstr.Arg(0), T);
            if AInstr.Arg(1).Typ = mtF64 then
              CheckUse(AInstr.Arg(1), mtF64)
            else
              CheckUse(AInstr.Arg(1), mtI64);
          end
          else if ArgCount(AInstr, 1) then
            CheckUse(AInstr.Arg(0), T);
        end;
      moCallHi:
        begin
          NeedDest(AInstr, True);
          if not (T in [mtI64, mtF64]) then
            Err('callhi yields i64 or f64');
          ArgCount(AInstr, 0);
        end;
    else
      NeedDest(AInstr, False);
    end;
end;

procedure TVerifier.CheckBlocks;
var
  I, J: Int;
  B: TMirBlock;
begin
  if FFunc.Blocks.Count = 0 then
    Err('the function has no blocks');
  for I := 0 to FFunc.Blocks.Count - 1 do
  begin
    B := FFunc.Block(I);
    FBlockName := B.Name;
    if FFunc.BlockIndex(B.Name) <> I then
      Err('duplicate block name');
    if B.Instrs.Count = 0 then
      Err('the block is empty')
    else
    begin
      if not MirIsTerminator(B.Instr(B.Instrs.Count - 1).Op) then
        Err('the block does not end in a terminator');
      for J := 0 to B.Instrs.Count - 2 do
        if MirIsTerminator(B.Instr(J).Op) then
          Err(MirOpName(B.Instr(J).Op) + ' is not the last instruction');
    end;
    for J := 0 to B.Instrs.Count - 1 do
    begin
      CheckInstr(B.Instr(J));
      { the second word is in its register only until something else runs }
      if (B.Instr(J).Op = moCallHi) and
         ((J = 0) or (not (B.Instr(J - 1).Op in [moCall, moCallInd])) or
          (not (B.Instr(J - 1).Typ in [mtI64, mtF64]))) then
        Err('callhi does not follow a call that returns i64 or f64');
    end;
  end;
  FBlockName := '';
end;

{ Forward data flow: the registers assigned on EVERY path to a point.  A
  block starts with the intersection of what its predecessors end with; the
  entry starts with the parameters. }
procedure TVerifier.CheckPaths;
var
  NB, NR, B, R, J, K, S: Int;
  InSet, OutSet: array of Boolean;
  Cur: array of Boolean;
  Changed, V: Boolean;
  Blk: TMirBlock;
  Ins: TMirInstr;
  Last: TMirInstr;
  Reported: array of Boolean;

  procedure Meet(ASucc: Int);
  var
    Q: Int;
  begin
    if ASucc <= 0 then
      Exit;   { unknown target, or the entry, whose start is fixed }
    for Q := 0 to NR - 1 do
      if InSet[ASucc * NR + Q] and (not OutSet[B * NR + Q]) then
      begin
        InSet[ASucc * NR + Q] := False;
        Changed := True;
      end;
  end;

begin
  NB := FFunc.Blocks.Count;
  NR := FFunc.RegCount;
  if (NB = 0) or (NR = 0) then
    Exit;
  SetLength(InSet, NB * NR);
  SetLength(OutSet, NB * NR);
  SetLength(Cur, NR);
  SetLength(Reported, NR);
  for J := 0 to NB * NR - 1 do
    InSet[J] := J >= NR;
  for J := 0 to FFunc.Params.Count - 1 do
    InSet[TMirParam(FFunc.Params.Items[J]).Reg] := True;
  for R := 0 to NR - 1 do
    Reported[R] := False;

  repeat
    Changed := False;
    for B := 0 to NB - 1 do
    begin
      Blk := FFunc.Block(B);
      for R := 0 to NR - 1 do
        OutSet[B * NR + R] := InSet[B * NR + R];
      for J := 0 to Blk.Instrs.Count - 1 do
        if Blk.Instr(J).Dest >= 0 then
          OutSet[B * NR + Blk.Instr(J).Dest] := True;
      Last := Blk.Instr(Blk.Instrs.Count - 1);
      if Last.Op = moBr then
        Meet(FFunc.BlockIndex(Last.Target))
      else if (Last.Op = moCondBr) or (Last.Op = moTry) then
      begin
        Meet(FFunc.BlockIndex(Last.Target));
        Meet(FFunc.BlockIndex(Last.ElseTarget));
      end;
    end;
  until not Changed;

  for B := 0 to NB - 1 do
  begin
    Blk := FFunc.Block(B);
    FBlockName := Blk.Name;
    for R := 0 to NR - 1 do
      Cur[R] := InSet[B * NR + R];
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins := Blk.Instr(J);
      for K := 0 to Ins.Args.Count - 1 do
        if Ins.Arg(K).IsReg then
        begin
          S := Ins.Arg(K).Reg;
          V := Cur[S];
          if (not V) and (not Reported[S]) then
          begin
            Reported[S] := True;
            Err('register %' + IntToStr(S) + ' may be used before it is assigned');
          end;
        end;
      if Ins.Dest >= 0 then
        Cur[Ins.Dest] := True;
    end;
  end;
  FBlockName := '';
end;

{ A managed slot holds one reference, and the function that has one returns
  only from its last block: the frame owns its slots up to there. }
procedure TVerifier.CheckManagedSlots;
var
  I, J, Ofs: Int;
  K: TMirArcKind;
  S: TMirSlot;
  Any: Boolean;
  B: TMirBlock;
begin
  Any := False;
  for I := 0 to FFunc.Slots.Count - 1 do
  begin
    S := TMirSlot(FFunc.Slots.Items[I]);
    if S.Managed then
    begin
      Any := True;
      if (S.Size <> 8) or (S.Align <> 8) then
        Err('managed slot $' + S.Name + ' must be 8 bytes, aligned to 8');
      if not (S.ArcKind in [akString, akClass, akDynArray, akWeak]) then
        Err('managed slot $' + S.Name + ' of a kind that is not supported');
      if S.Fields <> '' then
        Err('slot $' + S.Name + ' is one reference or a record of them, not both');
    end;
    if S.Fields <> '' then
    begin
      Any := True;
      if S.Align <> 8 then
        Err('record slot $' + S.Name + ' must be aligned to 8');
      for J := 0 to MirFieldCount(S.Fields) - 1 do
        if (not MirFieldAt(S.Fields, J, K, Ofs)) or (Ofs < 0) or (Ofs mod 8 <> 0) or
           (Ofs + 8 > S.Size) or not (K in [akString, akClass, akDynArray]) then
          Err('record slot $' + S.Name + ' lists a reference it cannot hold');
      if MirFieldCount(S.Fields) = 0 then
        Err('record slot $' + S.Name + ' lists no reference');
    end;
  end;
  if not Any then
    Exit;
  for I := 0 to FFunc.Blocks.Count - 2 do
  begin
    B := FFunc.Block(I);
    for J := 0 to B.Instrs.Count - 1 do
      if B.Instr(J).Op = moRet then
      begin
        FBlockName := B.Name;
        Err('a function with managed slots returns only from its last block');
        FBlockName := '';
      end;
  end;
end;

procedure TVerifier.Run;
var
  I, J, Before: Int;
  B: TMirBlock;
begin
  Before := FErrors.Count;
  SetLength(FDefType, FFunc.RegCount);
  for I := 0 to FFunc.RegCount - 1 do
    FDefType[I] := -1;
  for I := 0 to FFunc.Params.Count - 1 do
    NoteDef(TMirParam(FFunc.Params.Items[I]).Reg, TMirParam(FFunc.Params.Items[I]).Typ);
  for I := 0 to FFunc.Blocks.Count - 1 do
  begin
    B := FFunc.Block(I);
    FBlockName := B.Name;
    for J := 0 to B.Instrs.Count - 1 do
      if B.Instr(J).Dest >= 0 then
        NoteDef(B.Instr(J).Dest, B.Instr(J).Typ);
  end;
  FBlockName := '';
  CheckManagedSlots();
  CheckBlocks();
  if FErrors.Count = Before then
    CheckPaths();
end;

procedure MirVerifyFunction(AFunc: TMirFunction; AErrors: TStringList);
var
  V: TVerifier;
begin
  V := TVerifier.Create(AFunc, AErrors);
  try
    V.Run();
  finally
    V.Free();
  end;
end;

function MirVerifyModule(AModule: TMirModule): TStringList;
var
  I: Int;
begin
  Result := TStringList.Create();
  for I := 0 to AModule.Functions.Count - 1 do
    MirVerifyFunction(AModule.Func(I), Result);
end;

end.
