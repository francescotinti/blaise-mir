unit mir.arc;

{ Removes the retains and releases that can do nothing.

  A string literal is immortal: the runtime's retain and release look at its
  count and return.  When the operand of a retain or release is, in the same
  block, the address of a literal's characters (a literal's symbol plus the
  size of the header), the instruction is dropped.

  Only what is certain inside one block is used: registers are assigned more
  than once, so nothing is carried across a label. }

interface

uses
  Classes, SysUtils, Contnrs, mir.types, mir.instr;

{ The number of instructions removed. }
function MirDropDeadArc(AFunc: TMirFunction): Int;

implementation

const
  STR_HEADER = 24;

function IsLiteralSymbol(const AName: string): Boolean;
var
  I: Int;
begin
  Result := False;
  if (Length(AName) < 4) or (Copy(AName, 0, 3) <> '__s') then
    Exit;
  for I := 3 to Length(AName) - 1 do
    if (AName[I] < '0') or (AName[I] > '9') then
      Exit;
  Result := True;
end;

function MirDropDeadArc(AFunc: TMirFunction): Int;
var
  { 0: unknown; 1: a literal's symbol; 2: a literal's characters }
  Known: array of Int;
  B, J, R, K: Int;
  Blk: TMirBlock;
  X: TMirInstr;
begin
  Result := 0;
  SetLength(Known, AFunc.RegCount);
  for B := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(B);
    for R := 0 to AFunc.RegCount - 1 do
      Known[R] := 0;
    J := 0;
    while J < Blk.Instrs.Count do
    begin
      X := Blk.Instr(J);
      if (X.Op in [moRetain, moRelease]) and (X.ArcKind = akString) and X.Arg(0).IsReg and
         (Known[X.Arg(0).Reg] = 2) then
      begin
        Blk.Instrs.Delete(J);
        Result := Result + 1;
        Continue;
      end;
      if X.Dest >= 0 then
      begin
        K := 0;
        if (X.Op = moSymAddr) and IsLiteralSymbol(X.Sym) then
          K := 1
        else if (X.Op = moAdd) and X.Arg(0).IsReg and (Known[X.Arg(0).Reg] = 1) and
                (not X.Arg(1).IsReg) and (X.Arg(1).Value = STR_HEADER) then
          K := 2
        else if (X.Op = moCopy) and X.Arg(0).IsReg then
          K := Known[X.Arg(0).Reg];
        Known[X.Dest] := K;
      end;
      J := J + 1;
    end;
  end;
end;

end.
