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
  own result is placed before that. }

interface

uses
  mir.instr;

type
  TMirHomes = class
  public
    Cell: array of Int;     { the cell of each register; -1 for one never defined }
    Count: Int;             { cells in all }
    constructor Create(AFunc: TMirFunction);
  end;

implementation

constructor TMirHomes.Create(AFunc: TMirFunction);
var
  DefBlock, DefPos, LastUse, Free: array of Int;
  Own: array of Boolean;
  N, I, J, K, R, FreeCount, Next, First: Int;
  Blk: TMirBlock;
  Ins: TMirInstr;
  Op: TMirOperand;
begin
  N := AFunc.RegCount;
  SetLength(Cell, N);
  SetLength(DefBlock, N);
  SetLength(DefPos, N);
  SetLength(LastUse, N);
  SetLength(Free, N);
  SetLength(Own, N);
  for R := 0 to N - 1 do
  begin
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
        if (DefBlock[R] <> I) or (DefPos[R] >= J) then
          Own[R] := True
        else if J > LastUse[R] then
          LastUse[R] := J;
      end;
    end;
  end;
  Count := 0;
  for R := 0 to N - 1 do
    if Own[R] then
    begin
      Cell[R] := Count;
      Inc(Count);
    end;
  First := Count;
  for I := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(I);
    FreeCount := 0;
    Next := First;
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      Ins := Blk.Instr(J);
      R := Ins.Dest;
      if (R >= 0) and (not Own[R]) then
      begin
        if FreeCount > 0 then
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
        if Op.IsReg and (not Own[Op.Reg]) and (LastUse[Op.Reg] = J) then
        begin
          { read here for the last time: its cell is free from the next
            instruction on.  Marked, so that a register read twice by this
            instruction gives its cell back once. }
          LastUse[Op.Reg] := -2;
          Free[FreeCount] := Cell[Op.Reg];
          Inc(FreeCount);
        end;
      end;
      if (R >= 0) and (not Own[R]) and (LastUse[R] = -1) then
      begin
        { defined and never read }
        Free[FreeCount] := Cell[R];
        Inc(FreeCount);
      end;
    end;
    if Next > Count then
      Count := Next;
  end;
end;

end.
