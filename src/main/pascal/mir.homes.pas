{
    Blaise MIR - a mid-level IR for the Blaise Object Pascal compiler.

    Where each register of a function lives in the frame.
}
unit mir.homes;

{ The emitters keep every register in memory.  A cell for each makes the
  frame as long as the routine: a routine of thousands of instructions takes
  a hundred kilobytes for every activation, and a recursive one runs out of
  stack where upstream's does not.

  Most registers are the value of one step of an expression: defined once,
  read later in the same block and never again.  Such a register is dead
  after its last use, so its cell can hold the next one.  This pass gives
  those registers cells from a pool that every block starts over, and every
  other register a cell of its own: a parameter, a register assigned more
  than once, one read in another block, one read before its definition (the
  value of an earlier turn of a loop).

  The cell an instruction writes is never one of those it reads: a cell is
  given back after the instruction that last reads it, and the instruction's
  own result is placed before that.

  The cells used most, counted with the loops they are in, are then kept in
  A register read once, by the instruction right after the one that defines
  it and as the operand that instruction takes first, needs no cell at all:
  the emitters leave a result in their working register, and it is still
  there.  Such a register is Transient.

  machine registers instead of the frame: MIR_MACHINE_REGS of them, the
  registers a call preserves, so that nothing has to be saved around a call.
  The exception frame saves those registers too, and an exception coming
  back to a routine finds in them what they held when its try began.  So in
  a routine with a try only the cells of the pool are promoted: a value that
  lives in one block is never read after an exception has left that block,
  where a variable written inside the try and read in its handler would be
  stale.  Upstream promotes nothing in such a routine, for the same reason.

  Optimising (mir.opt), the homes are given another way: by a linear scan
  over live intervals (Allocate).  Every instruction of the routine has a
  position, in the order of the blocks.  The interval of a register goes
  from the first position where it is written, read or live to the last:
  for a register local to its block, its definition and its last use; for
  the others, what the liveness of the blocks says, with as many of them as
  the routine has.  Two registers whose intervals do not meet can share a
  place, so a machine register or a cell of the frame serves many of them
  in turn, variables included.  The intervals are taken in the order they
  start; each takes a free machine register, one a call does not preserve
  when no call is inside what it holds, or the place of a lighter interval,
  which goes to the frame; the frame's cells are shared the same way.

  A register live on entry to a handler lives in the frame, in a cell of
  its own: whatever the body assigned before the exception is there.  The
  others of a routine with a try are never read after an exception reaches
  it, and take machine registers as anywhere else. }

interface

uses
  mir.types, mir.instr, mir.live, mir.opt;

const
  MIR_MACHINE_REGS = 5;
  { the registers a call does not preserve that the emitters leave alone:
    numbered after the others }
  MIR_CALLER_REGS = 2;

var
  { False keeps every cell in the frame: for finding a fault. }
  MirHomesPromote: Boolean;

type
  TMirHomes = class
  public
    Cell: array of Int;     { the cell of each register; -1 for one never defined
                              and for a transient one }
    Transient: array of Boolean; { per register: lives only in the emitter's
                              working register, between two instructions }
    Count: Int;             { cells in all }
    Machine: array of Int;  { per cell: the machine register it lives in, 0 to
                              MIR_MACHINE_REGS - 1 for one a call preserves,
                              from MIR_MACHINE_REGS for one it does not, or
                              -1 for the frame }
    Crosses: array of Boolean; { per cell: it holds a value across a call }
    Frame: array of Int;    { per cell: its place in the frame, from 0; -1 for
                              a cell in a machine register }
    FrameCount: Int;        { cells in the frame }
    MachineUsed: Int;       { machine registers a call preserves in use: 0 to
                              MachineUsed - 1 }
    constructor Create(AFunc: TMirFunction);
  private
    procedure Promote(AFunc: TMirFunction; AFirstPool: Int);
    procedure Allocate(AFunc: TMirFunction);
  end;

{ True when AInstr takes register AReg as the operand an emitter loads into
  its working register first, and reads it nowhere else. }
function MirTakesFirst(AInstr: TMirInstr; AReg: Int): Boolean;

implementation

function MirTakesFirst(AInstr: TMirInstr; AReg: Int): Boolean;
var
  K, Times: Int;
begin
  Result := False;
  Times := 0;
  for K := 0 to AInstr.Args.Count - 1 do
    if AInstr.Arg(K).IsReg and (AInstr.Arg(K).Reg = AReg) then
      Inc(Times);
  if Times <> 1 then
    Exit;
  if AInstr.Op = moCall then
    { the arguments go to their registers one by one, the working register
      untouched; an argument on the stack passes through it }
    Result := AInstr.Args.Count <= 6
  else if MirOpt and (AInstr.Op = moICmp) and (AInstr.Args.Count = 2) and
          AInstr.Arg(1).IsReg and (AInstr.Arg(1).Reg = AReg) then
    { optimising: the second of a comparison of whole words, whose first is
      compared where it lives }
    Result := AInstr.Arg(0).IsReg and (AInstr.Arg(0).Typ in [mtI64, mtPtr])
  else if MirOpt and (AInstr.Op = moStore) and (AInstr.Addr = makReg) and
          AInstr.Arg(1).IsReg and (AInstr.Arg(1).Reg = AReg) then
    { optimising: the address of a store, whose value comes through the
      other register }
    Result := True
  else if MirIsIntBinary(AInstr.Op) or
          (AInstr.Op in [moCopy, moSExt, moZExt, moTrunc, moBitcast, moICmp, moLoad, moStore,
                         moCondBr, moRet, moRetain, moRelease]) then
    Result := (AInstr.Arg(0).IsReg and (AInstr.Arg(0).Reg = AReg)) or
              (AInstr.Op in [moAdd, moMul, moAnd, moOr, moXor]);   { either operand }
end;

{ Chooses the cells that live in machine registers. }
procedure TMirHomes.Promote(AFunc: TMirFunction; AFirstPool: Int);
var
  Weight: array of Int64;
  Depth: array of Int;
  I, J, K, T, C, Best: Int;
  W: Int64;
  Blk: TMirBlock;
  Ins: TMirInstr;
  HasTry: Boolean;

  function BlockIndex(const AName: string): Int;
  var
    B: Int;
  begin
    Result := -1;
    for B := 0 to AFunc.Blocks.Count - 1 do
      if AFunc.Block(B).Name = AName then
        Exit(B);
  end;

  procedure BackEdge(AFrom: Int; const ATarget: string);
  var
    B, To_: Int;
  begin
    if ATarget = '' then
      Exit;
    To_ := BlockIndex(ATarget);
    { a jump to an earlier block closes a loop over the blocks between }
    if (To_ >= 0) and (To_ <= AFrom) then
      for B := To_ to AFrom do
        if Depth[B] < 3 then
          Inc(Depth[B]);
  end;

begin
  SetLength(Machine, Count);
  SetLength(Frame, Count);
  SetLength(Weight, Count);
  SetLength(Depth, AFunc.Blocks.Count);
  for C := 0 to Count - 1 do
  begin
    Machine[C] := -1;
    Weight[C] := 0;
  end;
  MachineUsed := 0;
  HasTry := False;
  for I := 0 to AFunc.Blocks.Count - 1 do
    Depth[I] := 0;
  for I := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(I);
    if Blk.Instrs.Count = 0 then
      Continue;
    Ins := Blk.Instr(Blk.Instrs.Count - 1);
    if Ins.Op = moTry then
      HasTry := True;
    if Ins.Op in [moBr, moCondBr, moTry] then
    begin
      BackEdge(I, Ins.Target);
      BackEdge(I, Ins.ElseTarget);
    end;
  end;
  if MirHomesPromote then
  begin
    for I := 0 to AFunc.Blocks.Count - 1 do
    begin
      Blk := AFunc.Block(I);
      W := 1;
      for K := 1 to Depth[I] do
        W := W * 8;
      for J := 0 to Blk.Instrs.Count - 1 do
      begin
        Ins := Blk.Instr(J);
        if (Ins.Dest >= 0) and (Cell[Ins.Dest] >= 0) then
          Weight[Cell[Ins.Dest]] := Weight[Cell[Ins.Dest]] + W;
        for K := 0 to Ins.Args.Count - 1 do
          if Ins.Arg(K).IsReg and (Cell[Ins.Arg(K).Reg] >= 0) then
            Weight[Cell[Ins.Arg(K).Reg]] := Weight[Cell[Ins.Arg(K).Reg]] + W;
      end;
    end;
    { a cell that holds nothing across a call can live in a register calls
      do not preserve: nothing to save, so any use at all is worth it }
    for T := 0 to MIR_CALLER_REGS - 1 do
    begin
      Best := -1;
      W := 0;
      for C := 0 to Count - 1 do
        if (Machine[C] < 0) and (not Crosses[C]) and (Weight[C] > W) then
        begin
          Best := C;
          W := Weight[C];
        end;
      if Best < 0 then
        Break;
      Machine[Best] := MIR_MACHINE_REGS + T;
    end;
    for T := 0 to MIR_MACHINE_REGS - 1 do
    begin
      { saving and restoring a register costs two moves: a cell used less
        than that is better left in the frame }
      Best := -1;
      W := 1;
      for C := 0 to Count - 1 do
        if (Machine[C] < 0) and (Weight[C] > W) and ((not HasTry) or (C >= AFirstPool)) then
        begin
          Best := C;
          W := Weight[C];
        end;
      if Best < 0 then
        Break;
      Machine[Best] := MachineUsed;
      Inc(MachineUsed);
    end;
  end;
  FrameCount := 0;
  for C := 0 to Count - 1 do
    if Machine[C] >= 0 then
      Frame[C] := -1
    else
    begin
      Frame[C] := FrameCount;
      Inc(FrameCount);
    end;
end;

{ The linear scan: see the unit's comment. }
procedure TMirHomes.Allocate(AFunc: TMirFunction);
const
  FAR = 2000000000;
var
  DefBlock, DefPos, LastUse, Reads, GIdx, BStart, Depth, Succ1, Succ2: array of Int;
  IStart, IEnd, Head, Next, RegOf, SlotEnd, Where, GList: array of Int;
  Own, Cross, Pinned: array of Boolean;
  Weight: array of Int64;
  Use, Def, LiveIn, LiveOut, Live: array of Int64;
  N, NB, G, W, I, J, K, R, P, Q, M, Opened, Best, Slots, Total: Int;
  Wt, Low: Int64;
  Blk: TMirBlock;
  Ins: TMirInstr;
  Op: TMirOperand;
  Changed, HasTry: Boolean;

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

  procedure BackEdge(AFrom, ATo: Int);
  var
    B: Int;
  begin
    if (ATo >= 0) and (ATo <= AFrom) then
      for B := ATo to AFrom do
        if Depth[B] < 3 then
          Inc(Depth[B]);
  end;

  procedure Extend(AReg, APos: Int);
  begin
    if APos < IStart[AReg] then
      IStart[AReg] := APos;
    if APos > IEnd[AReg] then
      IEnd[AReg] := APos;
  end;

  function Has(const ASet: array of Int64; ABlock, AIndex: Int): Boolean;
  begin
    Result := (ASet[ABlock * W + AIndex div 64] and (Int64(1) shl (AIndex mod 64))) <> 0;
  end;

begin
  N := AFunc.RegCount;
  NB := AFunc.Blocks.Count;
  SetLength(Cell, N);
  SetLength(Transient, N);
  SetLength(DefBlock, N);
  SetLength(DefPos, N);
  SetLength(LastUse, N);
  SetLength(Reads, N);
  SetLength(GIdx, N);
  SetLength(Own, N);
  SetLength(Cross, N);
  SetLength(Pinned, N);
  SetLength(Weight, N);
  SetLength(IStart, N);
  SetLength(IEnd, N);
  SetLength(Next, N);
  SetLength(Where, N);
  SetLength(BStart, NB + 1);
  SetLength(Depth, NB);
  SetLength(Succ1, NB);
  SetLength(Succ2, NB);
  for R := 0 to N - 1 do
  begin
    Weight[R] := 0;
    Cell[R] := -1;
    Transient[R] := False;
    DefBlock[R] := -1;
    DefPos[R] := -1;
    LastUse[R] := -1;
    Reads[R] := 0;
    GIdx[R] := -1;
    Own[R] := False;
    Cross[R] := False;
    Pinned[R] := False;
    IStart[R] := FAR;
    IEnd[R] := -FAR;
    Where[R] := -1;
  end;
  for I := 0 to AFunc.Params.Count - 1 do
  begin
    R := TMirParam(AFunc.Params.Items[I]).Reg;
    Own[R] := True;
    Extend(R, -1);
    Weight[R] := 1;       { the move from the register it arrives in }
  end;
  { the positions, the successors, the loops }
  Total := 0;
  HasTry := False;
  for I := 0 to NB - 1 do
  begin
    Blk := AFunc.Block(I);
    BStart[I] := Total;
    Total := Total + Blk.Instrs.Count;
    Depth[I] := 0;
    Succ1[I] := -1;
    Succ2[I] := -1;
    if Blk.Instrs.Count > 0 then
    begin
      Ins := Blk.Instr(Blk.Instrs.Count - 1);
      if Ins.Op in [moBr, moCondBr, moTry] then
      begin
        Succ1[I] := BlockIndex(Ins.Target);
        Succ2[I] := BlockIndex(Ins.ElseTarget);
      end;
      if Ins.Op = moTry then
        HasTry := True;
    end;
  end;
  BStart[NB] := Total;
  for I := 0 to NB - 1 do
  begin
    BackEdge(I, Succ1[I]);
    BackEdge(I, Succ2[I]);
  end;
  { which registers are local to one block, as without the scan }
  for I := 0 to NB - 1 do
  begin
    Blk := AFunc.Block(I);
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      R := Blk.Instr(J).Dest;
      if R < 0 then
        Continue;
      if DefBlock[R] >= 0 then
        Own[R] := True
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
    Wt := 1;
    for K := 1 to Depth[I] do
      Wt := Wt * 8;
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins := Blk.Instr(J);
      if Ins.Dest >= 0 then
      begin
        R := Ins.Dest;
        Weight[R] := Weight[R] + Wt;
        Extend(R, BStart[I] + J);
      end;
      for K := 0 to Ins.Args.Count - 1 do
      begin
        Op := Ins.Arg(K);
        if not Op.IsReg then
          Continue;
        R := Op.Reg;
        Inc(Reads[R]);
        Weight[R] := Weight[R] + Wt;
        Extend(R, BStart[I] + J);
        if (DefBlock[R] <> I) or (DefPos[R] >= J) then
          Own[R] := True
        else if J > LastUse[R] then
          LastUse[R] := J;
      end;
    end;
  end;
  for R := 0 to N - 1 do
    if (not Own[R]) and (DefBlock[R] >= 0) and (Reads[R] = 1) and (LastUse[R] = DefPos[R] + 1) then
      Transient[R] := MirTakesFirst(AFunc.Block(DefBlock[R]).Instr(LastUse[R]), R);
  { a register local to its block: a call between its definition and a use }
  for I := 0 to NB - 1 do
  begin
    Blk := AFunc.Block(I);
    K := -1;
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins := Blk.Instr(J);
      for Q := 0 to Ins.Args.Count - 1 do
        if Ins.Arg(Q).IsReg then
        begin
          R := Ins.Arg(Q).Reg;
          if (not Own[R]) and (K > DefPos[R]) then
            Cross[R] := True;
        end;
      if MirCalls(Ins) then
        K := J;
    end;
  end;
  { the others: live where the blocks' equations say }
  G := 0;
  SetLength(GList, N);
  for R := 0 to N - 1 do
    if Own[R] then
    begin
      GIdx[R] := G;
      GList[G] := R;
      Inc(G);
    end;
  if G > 0 then
  begin
    W := (G + 63) div 64;
    SetLength(Use, NB * W);
    SetLength(Def, NB * W);
    SetLength(LiveIn, NB * W);
    SetLength(LiveOut, NB * W);
    SetLength(Live, W);
    for I := 0 to NB * W - 1 do
    begin
      Use[I] := 0;
      Def[I] := 0;
      LiveIn[I] := 0;
      LiveOut[I] := 0;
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
            Q := GIdx[Ins.Arg(K).Reg];
            if (Q >= 0) and not Has(Def, I, Q) then
              Use[I * W + Q div 64] := Use[I * W + Q div 64] or (Int64(1) shl (Q mod 64));
          end;
        if Ins.Dest >= 0 then
        begin
          Q := GIdx[Ins.Dest];
          if Q >= 0 then
            Def[I * W + Q div 64] := Def[I * W + Q div 64] or (Int64(1) shl (Q mod 64));
        end;
      end;
    end;
    repeat
      Changed := False;
      for I := NB - 1 downto 0 do
        for K := 0 to W - 1 do
        begin
          Low := 0;
          if Succ1[I] >= 0 then
            Low := Low or LiveIn[Succ1[I] * W + K];
          if Succ2[I] >= 0 then
            Low := Low or LiveIn[Succ2[I] * W + K];
          Wt := Use[I * W + K] or (Low and not Def[I * W + K]);
          if (Low <> LiveOut[I * W + K]) or (Wt <> LiveIn[I * W + K]) then
          begin
            LiveOut[I * W + K] := Low;
            LiveIn[I * W + K] := Wt;
            Changed := True;
          end;
        end;
    until not Changed;
    { live into or out of a block: there from its first or to its last
      position; live on entry to a handler: in the frame }
    for R := 0 to N - 1 do
    begin
      Q := GIdx[R];
      if Q < 0 then
        Continue;
      for I := 0 to NB - 1 do
      begin
        if Has(LiveIn, I, Q) then
          Extend(R, BStart[I]);
        if Has(LiveOut, I, Q) and (BStart[I + 1] > BStart[I]) then
          Extend(R, BStart[I + 1] - 1);
      end;
    end;
    if HasTry then
      for I := 0 to NB - 1 do
      begin
        Blk := AFunc.Block(I);
        if (Blk.Instrs.Count = 0) or (Blk.Instr(Blk.Instrs.Count - 1).Op <> moTry) then
          Continue;
        P := BlockIndex(Blk.Instr(Blk.Instrs.Count - 1).ElseTarget);
        if P < 0 then
          Continue;
        for R := 0 to N - 1 do
          if (GIdx[R] >= 0) and Has(LiveIn, P, GIdx[R]) then
            Pinned[R] := True;
      end;
    { live after an instruction that calls and does not write it }
    for I := 0 to NB - 1 do
    begin
      Blk := AFunc.Block(I);
      for K := 0 to W - 1 do
        Live[K] := LiveOut[I * W + K];
      for J := Blk.Instrs.Count - 1 downto 0 do
      begin
        Ins := Blk.Instr(J);
        Q := -1;
        if Ins.Dest >= 0 then
          Q := GIdx[Ins.Dest];
        if MirCalls(Ins) then
          for P := 0 to G - 1 do
            if (P <> Q) and ((Live[P div 64] and (Int64(1) shl (P mod 64))) <> 0) then
              Cross[GList[P]] := True;
        if Q >= 0 then
          Live[Q div 64] := Live[Q div 64] and not (Int64(1) shl (Q mod 64));
        for K := 0 to Ins.Args.Count - 1 do
          if Ins.Arg(K).IsReg then
          begin
            P := GIdx[Ins.Arg(K).Reg];
            if P >= 0 then
              Live[P div 64] := Live[P div 64] or (Int64(1) shl (P mod 64));
          end;
      end;
    end;
  end;
  { the intervals in the order they start }
  SetLength(Head, Total + 2);
  for I := 0 to Total + 1 do
    Head[I] := -1;
  for R := N - 1 downto 0 do
    if (IStart[R] <= IEnd[R]) and not Transient[R] then
    begin
      Next[R] := Head[IStart[R] + 1];
      Head[IStart[R] + 1] := R;
    end;
  SetLength(RegOf, MIR_MACHINE_REGS + MIR_CALLER_REGS);
  for M := 0 to MIR_MACHINE_REGS + MIR_CALLER_REGS - 1 do
    RegOf[M] := -1;
  Opened := 0;
  for P := 0 to Total + 1 do
  begin
    R := Head[P];
    while R >= 0 do
    begin
      for M := 0 to MIR_MACHINE_REGS + MIR_CALLER_REGS - 1 do
        if (RegOf[M] >= 0) and (IEnd[RegOf[M]] < P - 1) then
          RegOf[M] := -1;
      if not Pinned[R] then
      begin
        Best := -1;
        if not Cross[R] then
          for M := MIR_MACHINE_REGS to MIR_MACHINE_REGS + MIR_CALLER_REGS - 1 do
            if (Best < 0) and (RegOf[M] < 0) then
              Best := M;
        if Best < 0 then
          for M := 0 to Opened - 1 do
            if (Best < 0) and (RegOf[M] < 0) then
              Best := M;
        { saving and restoring a register costs two moves }
        if (Best < 0) and (Opened < MIR_MACHINE_REGS) and (Weight[R] > 2) then
        begin
          Best := Opened;
          Inc(Opened);
        end;
        if Best < 0 then
        begin
          { the lightest of those that hold a register it could take }
          Low := Weight[R];
          for M := 0 to MIR_MACHINE_REGS + MIR_CALLER_REGS - 1 do
            if (RegOf[M] >= 0) and ((M < Opened) or ((M >= MIR_MACHINE_REGS) and not Cross[R])) and
               (Weight[RegOf[M]] < Low) then
            begin
              Low := Weight[RegOf[M]];
              Best := M;
            end;
          if Best >= 0 then
            Where[RegOf[Best]] := -1;
        end;
        if Best >= 0 then
        begin
          RegOf[Best] := R;
          Where[R] := Best;
        end;
      end;
      R := Next[R];
    end;
  end;
  { the frame's cells, shared the same way }
  Slots := 0;
  SetLength(SlotEnd, 0);
  for P := 0 to Total + 1 do
  begin
    R := Head[P];
    while R >= 0 do
    begin
      Cell[R] := R;
      if Where[R] < 0 then
      begin
        Best := -1;
        if not Pinned[R] then
          for M := 0 to Slots - 1 do
            if (Best < 0) and (SlotEnd[M] < P - 1) then
              Best := M;
        if Best < 0 then
        begin
          Best := Slots;
          Inc(Slots);
          SetLength(SlotEnd, Slots);
        end;
        if Pinned[R] then
          SlotEnd[Best] := FAR
        else
          SlotEnd[Best] := IEnd[R];
        Where[R] := -2 - Best;
      end;
      R := Next[R];
    end;
  end;
  Count := N;
  SetLength(Machine, N);
  SetLength(Frame, N);
  SetLength(Crosses, N);
  for R := 0 to N - 1 do
  begin
    Machine[R] := -1;
    Frame[R] := -1;
    Crosses[R] := Cross[R];
    if Cell[R] >= 0 then
    begin
      if Where[R] >= 0 then
        Machine[R] := Where[R]
      else
        Frame[R] := -2 - Where[R];
    end;
  end;
  FrameCount := Slots;
  MachineUsed := Opened;
end;

constructor TMirHomes.Create(AFunc: TMirFunction);
var
  DefBlock, DefPos, LastUse, Free, FreeX, Reads: array of Int;
  Own: array of Boolean;
  N, I, J, K, R, FreeCount, FreeXCount, Next, NextX, MaxPlain, MaxX, First: Int;
  L: TMirLive;
  Blk: TMirBlock;
  Ins: TMirInstr;
  Op: TMirOperand;
begin
  if MirOpt and MirHomesPromote and (AFunc.DebugVars = nil) then
  begin
    Allocate(AFunc);
    Exit;
  end;
  N := AFunc.RegCount;
  SetLength(Cell, N);
  SetLength(DefBlock, N);
  SetLength(DefPos, N);
  SetLength(LastUse, N);
  SetLength(Free, N);
  SetLength(FreeX, N);
  SetLength(Own, N);
  L := TMirLive.Create(AFunc);
  SetLength(Reads, N);
  SetLength(Transient, N);
  for R := 0 to N - 1 do
  begin
    Reads[R] := 0;
    Transient[R] := False;
    Cell[R] := -1;
    DefBlock[R] := -1;
    DefPos[R] := -1;
    LastUse[R] := -1;
    Own[R] := False;
  end;
  for I := 0 to AFunc.Params.Count - 1 do
    Own[TMirParam(AFunc.Params.Items[I]).Reg] := True;
  { where each register is defined; one defined twice keeps its own cell }
  for I := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(I);
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      R := Blk.Instr(J).Dest;
      if R < 0 then
        Continue;
      if DefBlock[R] >= 0 then
        Own[R] := True
      else
      begin
        DefBlock[R] := I;
        DefPos[R] := J;
      end;
    end;
  end;
  { where each is last read; one read outside its block, or not after its
    definition, keeps its own cell }
  for I := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(I);
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins := Blk.Instr(J);
      for K := 0 to Ins.Args.Count - 1 do
      begin
        Op := Ins.Arg(K);
        if not Op.IsReg then
          Continue;
        R := Op.Reg;
        Inc(Reads[R]);
        if (DefBlock[R] <> I) or (DefPos[R] >= J) then
          Own[R] := True
        else if J > LastUse[R] then
          LastUse[R] := J;
      end;
    end;
  end;
  { a variable a debugger is told of keeps a cell of its own, for as long
    as the routine runs }
  if AFunc.DebugVars <> nil then
    for I := 0 to AFunc.DebugVars.Count - 1 do
    begin
      if TMirDebugVar(AFunc.DebugVars.Items[I]).Reg >= 0 then
        Own[TMirDebugVar(AFunc.DebugVars.Items[I]).Reg] := True;
      if TMirDebugVar(AFunc.DebugVars.Items[I]).IsOpen and
         (TMirDebugVar(AFunc.DebugVars.Items[I]).HighReg >= 0) then
        Own[TMirDebugVar(AFunc.DebugVars.Items[I]).HighReg] := True;
    end;
  if MirHomesPromote then
    for R := 0 to N - 1 do
      if (not Own[R]) and (DefBlock[R] >= 0) and (Reads[R] = 1) and (LastUse[R] = DefPos[R] + 1) then
        Transient[R] := MirTakesFirst(AFunc.Block(DefBlock[R]).Instr(LastUse[R]), R);
  Count := 0;
  for R := 0 to N - 1 do
    if Own[R] then
    begin
      Cell[R] := Count;
      Inc(Count);
    end;
  First := Count;
  { two pools, numbered apart until both are counted: the cells of the
    registers that hold nothing across a call, and those of the others }
  MaxPlain := 0;
  MaxX := 0;
  for I := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(I);
    FreeCount := 0;
    FreeXCount := 0;
    Next := 0;
    NextX := 0;
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins := Blk.Instr(J);
      R := Ins.Dest;
      if (R >= 0) and (not Own[R]) and (not Transient[R]) then
      begin
        if L.AcrossCall[R] then
        begin
          if FreeXCount > 0 then
          begin
            Dec(FreeXCount);
            Cell[R] := FreeX[FreeXCount];
          end
          else
          begin
            Cell[R] := NextX;
            Inc(NextX);
          end;
        end
        else if FreeCount > 0 then
        begin
          Dec(FreeCount);
          Cell[R] := Free[FreeCount];
        end
        else
        begin
          Cell[R] := Next;
          Inc(Next);
        end;
      end;
      for K := 0 to Ins.Args.Count - 1 do
      begin
        Op := Ins.Arg(K);
        if Op.IsReg and (not Own[Op.Reg]) and (not Transient[Op.Reg]) and (LastUse[Op.Reg] = J) then
        begin
          { read here for the last time: its cell is free from the next
            instruction on.  Marked, so that a register read twice by this
            instruction gives its cell back once. }
          LastUse[Op.Reg] := -2;
          if L.AcrossCall[Op.Reg] then
          begin
            FreeX[FreeXCount] := Cell[Op.Reg];
            Inc(FreeXCount);
          end
          else
          begin
            Free[FreeCount] := Cell[Op.Reg];
            Inc(FreeCount);
          end;
        end;
      end;
      if (R >= 0) and (not Own[R]) and (not Transient[R]) and (LastUse[R] = -1) then
      begin
        { defined and never read }
        if L.AcrossCall[R] then
        begin
          FreeX[FreeXCount] := Cell[R];
          Inc(FreeXCount);
        end
        else
        begin
          Free[FreeCount] := Cell[R];
          Inc(FreeCount);
        end;
      end;
    end;
    if Next > MaxPlain then
      MaxPlain := Next;
    if NextX > MaxX then
      MaxX := NextX;
  end;
  for R := 0 to N - 1 do
    if (not Own[R]) and (Cell[R] >= 0) then
    begin
      if L.AcrossCall[R] then
        Cell[R] := First + MaxPlain + Cell[R]
      else
        Cell[R] := First + Cell[R];
    end;
  Count := First + MaxPlain + MaxX;
  SetLength(Crosses, Count);
  for I := 0 to Count - 1 do
    Crosses[I] := I >= First + MaxPlain;
  for R := 0 to N - 1 do
    if Own[R] and L.AcrossCall[R] then
      Crosses[Cell[R]] := True;
  L.Free();
  Promote(AFunc, First);
end;

initialization
  MirHomesPromote := True;

end.
