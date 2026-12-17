{
    Blaise MIR - a mid-level IR for the Blaise Object Pascal compiler.

    Which registers are live where.
}
unit mir.live;

{ A register is live at a point when some path from there reads it before
  writing it.  Most registers are the value of one step of an expression,
  written once and read in the same block: nothing needs to be computed for
  those.  The others - a parameter, a variable of the source, a value that
  leaves its block - are few in a routine, and this unit follows up to 64
  of them, one bit each, with the usual backward equations over the blocks:

      in(b)  = reads(b) or (out(b) and not writes(b))
      out(b) = the union of in(s) over the successors s of b

  Two things are built on it.  A copy into a register that nothing reads
  afterwards is removed: the zero every variable and every Result starts
  with, when each path assigns it before reading it.  And mir.homes learns
  which registers are never live across an instruction that calls: those
  can sit in machine registers a call does not preserve, which cost nothing
  to use.

  A routine with a try is left alone: an exception goes from any point of
  the protected body to the handler, and those paths are not in the blocks'
  terminators. }

interface

uses
  mir.instr;

const
  MIR_LIVE_MAX = 64;

type
  TMirLive = class
  public
    Usable: Boolean;          { False for a routine with a try }
    Index: array of Int;      { per register: its bit, or -1 for one that is
                                not followed }
    Followed: Int;            { bits in use }
    Dropped: Boolean;         { some register that needed a bit got none }
    Needs: array of Boolean;  { per register: it is not local to one block }
    LiveOut: array of Int64;  { per block }
    AcrossCall: array of Boolean; { per register: it holds a value some
                                instruction that calls has to leave intact }
    constructor Create(AFunc: TMirFunction);
    { The bits of the registers AInstr reads. }
    function Reads(AInstr: TMirInstr): Int64;
    { The bit of the register AInstr writes, or 0. }
    function Writes(AInstr: TMirInstr): Int64;
  end;

{ True for an instruction whose code calls a routine: what is in a register
  a call does not preserve is lost across it. }
function MirCalls(AInstr: TMirInstr): Boolean;

{ Removes the copies into registers that are not live afterwards.  Gives
  the number removed. }
function MirDropDeadCopies(AFunc: TMirFunction): Int;

implementation

function MirCalls(AInstr: TMirInstr): Boolean;
begin
  Result := AInstr.Op in [moCall, moCallInd, moRetain, moRelease, moBoundsCheck, moTry,
    moSIToFP, moFPToSI, moFPRound, moFPExt, moFPTrunc, moFSqrt, moFAdd, moFSub, moFMul, moFDiv, moFCmp];
end;

function Bit(AIndex: Int): Int64;
begin
  Result := Int64(1) shl AIndex;
end;

constructor TMirLive.Create(AFunc: TMirFunction);
var
  DefBlock, DefPos: array of Int;
  Use, Def, LiveIn: array of Int64;
  Succ1, Succ2: array of Int;
  N, NB, I, J, K, R: Int;
  Blk: TMirBlock;
  Ins: TMirInstr;
  M, D, Out_: Int64;
  Changed: Boolean;

  function BlockIndex(const AName: string): Int;
  var
    B: Int;
  begin
    Result := -1;
    if AName = '' then
      Exit;
    for B := 0 to NB - 1 do
      if AFunc.Block(B).Name = AName then
        Exit(B);
  end;

begin
  N := AFunc.RegCount;
  NB := AFunc.Blocks.Count;
  Usable := True;
  Dropped := False;
  Followed := 0;
  SetLength(Index, N);
  SetLength(Needs, N);
  SetLength(DefBlock, N);
  SetLength(DefPos, N);
  SetLength(LiveOut, NB);
  for R := 0 to N - 1 do
  begin
    Index[R] := -1;
    Needs[R] := False;
    DefBlock[R] := -1;
    DefPos[R] := -1;
  end;
  SetLength(AcrossCall, N);
  for I := 0 to NB - 1 do
    LiveOut[I] := 0;
  for I := 0 to NB - 1 do
  begin
    Blk := AFunc.Block(I);
    if (Blk.Instrs.Count > 0) and (Blk.Instr(Blk.Instrs.Count - 1).Op = moTry) then
      Usable := False;
  end;
  for R := 0 to N - 1 do
    AcrossCall[R] := not Usable;
  if not Usable then
    Exit;
  { the registers that are not local to one block: a parameter, one written
    twice, one read outside the block that writes it or before it is written }
  for I := 0 to AFunc.Params.Count - 1 do
    Needs[TMirParam(AFunc.Params.Items[I]).Reg] := True;
  for I := 0 to NB - 1 do
  begin
    Blk := AFunc.Block(I);
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      R := Blk.Instr(J).Dest;
      if R < 0 then
        Continue;
      if DefBlock[R] >= 0 then
        Needs[R] := True
      else
      begin
        DefBlock[R] := I;
        DefPos[R] := J;
      end;
    end;
  end;
  for I := 0 to NB - 1 do
  begin
    Blk := AFunc.Block(I);
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins := Blk.Instr(J);
      for K := 0 to Ins.Args.Count - 1 do
        if Ins.Arg(K).IsReg then
        begin
          R := Ins.Arg(K).Reg;
          if (DefBlock[R] <> I) or (DefPos[R] >= J) then
            Needs[R] := True;
        end;
    end;
  end;
  for R := 0 to N - 1 do
    if Needs[R] then
    begin
      if Followed < MIR_LIVE_MAX then
      begin
        Index[R] := Followed;
        Inc(Followed);
      end
      else
      begin
        Dropped := True;
        AcrossCall[R] := True;
      end;
    end;
  { a register local to its block: written, then read, with a call between }
  for I := 0 to NB - 1 do
  begin
    Blk := AFunc.Block(I);
    K := -1;
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins := Blk.Instr(J);
      for R := 0 to Ins.Args.Count - 1 do
        if Ins.Arg(R).IsReg and (not Needs[Ins.Arg(R).Reg]) and (K > DefPos[Ins.Arg(R).Reg]) then
          AcrossCall[Ins.Arg(R).Reg] := True;
      if MirCalls(Ins) then
        K := J;
    end;
  end;
  if Followed = 0 then
    Exit;
  SetLength(Use, NB);
  SetLength(Def, NB);
  SetLength(LiveIn, NB);
  SetLength(Succ1, NB);
  SetLength(Succ2, NB);
  for I := 0 to NB - 1 do
  begin
    Blk := AFunc.Block(I);
    Use[I] := 0;
    Def[I] := 0;
    LiveIn[I] := 0;
    Succ1[I] := -1;
    Succ2[I] := -1;
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins := Blk.Instr(J);
      M := Reads(Ins);
      Use[I] := Use[I] or (M and not Def[I]);
      Def[I] := Def[I] or Writes(Ins);
    end;
    if Blk.Instrs.Count > 0 then
    begin
      Ins := Blk.Instr(Blk.Instrs.Count - 1);
      if Ins.Op in [moBr, moCondBr] then
      begin
        Succ1[I] := BlockIndex(Ins.Target);
        Succ2[I] := BlockIndex(Ins.ElseTarget);
      end;
    end;
  end;
  repeat
    Changed := False;
    for I := NB - 1 downto 0 do
    begin
      Out_ := 0;
      if Succ1[I] >= 0 then
        Out_ := Out_ or LiveIn[Succ1[I]];
      if Succ2[I] >= 0 then
        Out_ := Out_ or LiveIn[Succ2[I]];
      D := Use[I] or (Out_ and not Def[I]);
      if (Out_ <> LiveOut[I]) or (D <> LiveIn[I]) then
      begin
        LiveOut[I] := Out_;
        LiveIn[I] := D;
        Changed := True;
      end;
    end;
  until not Changed;
  { the followed ones: live after a call that does not write them }
  M := 0;
  for I := 0 to NB - 1 do
  begin
    Blk := AFunc.Block(I);
    Out_ := LiveOut[I];
    for J := Blk.Instrs.Count - 1 downto 0 do
    begin
      Ins := Blk.Instr(J);
      D := Writes(Ins);
      if MirCalls(Ins) then
        M := M or (Out_ and not D);
      Out_ := (Out_ and not D) or Reads(Ins);
    end;
  end;
  for R := 0 to N - 1 do
    if (Index[R] >= 0) and ((M and Bit(Index[R])) <> 0) then
      AcrossCall[R] := True;
end;

function TMirLive.Reads(AInstr: TMirInstr): Int64;
var
  K: Int;
begin
  Result := 0;
  for K := 0 to AInstr.Args.Count - 1 do
    if AInstr.Arg(K).IsReg and (Index[AInstr.Arg(K).Reg] >= 0) then
      Result := Result or Bit(Index[AInstr.Arg(K).Reg]);
end;

function TMirLive.Writes(AInstr: TMirInstr): Int64;
begin
  Result := 0;
  if (AInstr.Dest >= 0) and (Index[AInstr.Dest] >= 0) then
    Result := Bit(Index[AInstr.Dest]);
end;

function MirDropDeadCopies(AFunc: TMirFunction): Int;
var
  L: TMirLive;
  I, J: Int;
  Blk: TMirBlock;
  Ins: TMirInstr;
  Live, W: Int64;
begin
  Result := 0;
  L := TMirLive.Create(AFunc);
  if L.Usable and (L.Followed > 0) then
    for I := 0 to AFunc.Blocks.Count - 1 do
    begin
      Blk := AFunc.Block(I);
      Live := L.LiveOut[I];
      for J := Blk.Instrs.Count - 1 downto 0 do
      begin
        Ins := Blk.Instr(J);
        W := L.Writes(Ins);
        if (Ins.Op = moCopy) and (W <> 0) and ((Live and W) = 0) then
        begin
          { nothing reads what it writes }
          Blk.Instrs.Delete(J);
          Inc(Result);
          Continue;
        end;
        Live := (Live and not W) or L.Reads(Ins);
      end;
    end;
  L.Free();
end;

end.
