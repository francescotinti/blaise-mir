{
    Blaise MIR - a mid-level IR for the Blaise Object Pascal compiler.

    The optimiser: its switch, and the passes over the IR.
}
unit mir.opt;

{ What blaise-mir writes without the switch is what every check compares
  with upstream's builds, and it does not change when a pass is added: each
  pass, and each choice the emitter makes for it, asks MirOpt.  The switch
  is off for a build made for a debugger, whose variables have to stay
  where their description says.

  Addresses.  The lowering computes every address as a value of its own:
  the address of a slot, of a symbol, of a field (an object plus a
  constant), and then loads or stores through the register that holds it.
  The machine has one instruction for the lot.  MirFoldAddresses rewrites
  each load and store to name what its address starts from and the constant
  added (mir.instr: Addr, Disp), and removes the computations nothing reads
  any more.

  - The address of a slot or of a symbol is the same wherever the function
    is: a register that only ever holds one (defined once, by slotaddr or
    symaddr, or by a constant added to such a register) is replaced in
    every load and store of the function.
  - A register plus a constant is replaced by the register and the constant
    inside one block, and only while neither register is assigned again:
    registers are not in SSA form.
  - The address of a slot or a symbol plus a constant, where it is still a
    value (an argument, say), is one slotaddr or symaddr with the constant.

  Cleanup.  MirCleanBlocks goes down each block knowing what it can of the
  registers and of memory, and rewrites what it reads:

  - a register that holds a constant is read as the constant, one that is a
    copy of another as the other; a conversion or an operation on constants
    is the constant.  A narrow value is kept zero-extended, so a constant
    stands for exactly the bits the register would hold.
  - an operation or a load made before in the block, on operands that have
    not changed, is not made again; a load after a store to the same place
    is the value stored.  A store forgets what was loaded from a place it
    may overlap; a call, a retain or a release (which may run a destructor)
    forgets all of memory but the slots whose address nothing takes.
  - what a register is known to hold is forgotten when it is assigned.
    A register assigned once in the function holds the same value wherever
    it is read, so its constant or its source is known in every block.

  Nothing is known at the start of a block: no fact crosses a jump but those
  of the registers assigned once.  No store, call, retain or release is ever
  removed, and no load: only values recomputed.  MirDropDeadValues then
  removes the computations nothing reads. }

interface

uses
  Classes, SysUtils, mir.types, mir.instr;

var
  { --mir-opt: the passes that make the code smaller and faster. }
  MirOpt: Boolean;

{ The number of loads and stores rewritten. }
function MirFoldAddresses(AFunc: TMirFunction): Int;

{ The number of instructions rewritten. }
function MirCleanBlocks(AFunc: TMirFunction): Int;

{ All of it, in order, on one function. }
procedure MirOptimise(AFunc: TMirFunction);

{ Removes the computations with no effect whose result nothing reads.  The
  number removed. }
function MirDropDeadValues(AFunc: TMirFunction): Int;

implementation

const
  DISP_MAX = 1000000000;

function InDisp(AValue: Int64): Boolean;
begin
  Result := (AValue > -DISP_MAX) and (AValue < DISP_MAX);
end;

{ ARes := AReg + AConst for an add or a sub of a register and a constant,
  whole words. }
function RegPlusConst(X: TMirInstr; out AReg: Int; out AConst: Int64): Boolean;
begin
  Result := False;
  if not (X.Op in [moAdd, moSub]) or (X.Dest < 0) or not (X.Typ in [mtI64, mtPtr]) or
     (X.Args.Count <> 2) then
    Exit;
  if X.Arg(0).IsReg and (not X.Arg(1).IsReg) and (X.Arg(0).Typ in [mtI64, mtPtr]) and
     InDisp(X.Arg(1).Value) then
  begin
    AReg := X.Arg(0).Reg;
    AConst := X.Arg(1).Value;
    if X.Op = moSub then
      AConst := -AConst;
    Exit(True);
  end;
  if (X.Op = moAdd) and X.Arg(1).IsReg and (not X.Arg(0).IsReg) and
     (X.Arg(1).Typ in [mtI64, mtPtr]) and InDisp(X.Arg(0).Value) then
  begin
    AReg := X.Arg(1).Reg;
    AConst := X.Arg(0).Value;
    Exit(True);
  end;
end;

function MirFoldAddresses(AFunc: TMirFunction): Int;
var
  Defs: array of Int;           { per register: how many instructions assign it }
  Kind: array of TMirAddrKind;  { per register: makReg when it is no fixed address }
  Sym: array of string;
  Ofs: array of Int64;
  { inside a block: the register and the constant a register is the sum of }
  SumOf: array of Int;
  SumC: array of Int64;
  N, B, J, R, K, A, Src: Int;
  C: Int64;
  Blk: TMirBlock;
  X: TMirInstr;
  O: TMirOperand;
  Changed: Boolean;
begin
  Result := 0;
  N := AFunc.RegCount;
  SetLength(Defs, N);
  SetLength(Kind, N);
  SetLength(Sym, N);
  SetLength(Ofs, N);
  SetLength(SumOf, N);
  SetLength(SumC, N);
  for R := 0 to N - 1 do
  begin
    Defs[R] := 0;
    Kind[R] := makReg;
    Sym[R] := '';
    Ofs[R] := 0;
  end;
  for K := 0 to AFunc.Params.Count - 1 do
  begin
    R := TMirParam(AFunc.Params.Items[K]).Reg;
    Inc(Defs[R]);
  end;
  for B := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(B);
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      X := Blk.Instr(J);
      if X.Dest >= 0 then
        Inc(Defs[X.Dest]);
    end;
  end;
  { the registers that are a fixed address, whatever the order of the blocks }
  repeat
    Changed := False;
    for B := 0 to AFunc.Blocks.Count - 1 do
    begin
      Blk := AFunc.Block(B);
      for J := 0 to Blk.Instrs.Count - 1 do
      begin
        X := Blk.Instr(J);
        if (X.Dest < 0) or (Defs[X.Dest] <> 1) or (Kind[X.Dest] <> makReg) then
          Continue;
        if X.Op = moSlotAddr then
        begin
          Kind[X.Dest] := makSlot;
          Sym[X.Dest] := X.Sym;
          Ofs[X.Dest] := X.Disp;
          Changed := True;
        end
        else if X.Op = moSymAddr then
        begin
          Kind[X.Dest] := makSym;
          Sym[X.Dest] := X.Sym;
          Ofs[X.Dest] := X.Disp;
          Changed := True;
        end
        else if RegPlusConst(X, Src, C) and (Kind[Src] <> makReg) and InDisp(Ofs[Src] + C) then
        begin
          Kind[X.Dest] := Kind[Src];
          Sym[X.Dest] := Sym[Src];
          Ofs[X.Dest] := Ofs[Src] + C;
          Changed := True;
        end;
      end;
    end;
  until not Changed;
  { a fixed address plus a constant is one instruction }
  for B := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(B);
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      X := Blk.Instr(J);
      if (X.Dest >= 0) and (Kind[X.Dest] <> makReg) and (X.Op in [moAdd, moSub]) and
         (X.Typ = mtPtr) then
      begin
        if Kind[X.Dest] = makSlot then
          X.Op := moSlotAddr
        else
          X.Op := moSymAddr;
        X.Sym := Sym[X.Dest];
        X.Disp := Ofs[X.Dest];
        X.Args.Clear();
        Inc(Result);
      end;
    end;
  end;
  for B := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(B);
    for R := 0 to N - 1 do
      SumOf[R] := -1;
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      X := Blk.Instr(J);
      if (X.Op in [moLoad, moStore]) and (X.Addr = makReg) then
      begin
        A := 0;
        if X.Op = moStore then
          A := 1;
        O := X.Arg(A);
        if O.IsReg and (Kind[O.Reg] <> makReg) and InDisp(X.Disp + Ofs[O.Reg]) then
        begin
          X.Addr := Kind[O.Reg];
          X.Sym := Sym[O.Reg];
          X.Disp := X.Disp + Ofs[O.Reg];
          X.Args.Delete(A);
          Inc(Result);
        end
        else if O.IsReg and (SumOf[O.Reg] >= 0) and InDisp(X.Disp + SumC[O.Reg]) then
        begin
          X.Disp := X.Disp + SumC[O.Reg];
          O.Reg := SumOf[O.Reg];
          Inc(Result);
        end;
      end;
      if X.Dest >= 0 then
      begin
        { what was known of the register assigned, and of the sums made
          with it, is gone }
        SumOf[X.Dest] := -1;
        for R := 0 to N - 1 do
          if SumOf[R] = X.Dest then
            SumOf[R] := -1;
        if RegPlusConst(X, Src, C) and (Src <> X.Dest) then
        begin
          { a sum of a sum is the first register and both constants }
          if (SumOf[Src] >= 0) and InDisp(SumC[Src] + C) then
          begin
            SumOf[X.Dest] := SumOf[Src];
            SumC[X.Dest] := SumC[Src] + C;
          end
          else
          begin
            SumOf[X.Dest] := Src;
            SumC[X.Dest] := C;
          end;
        end;
      end;
    end;
  end;
end;

function Masked(AValue: Int64; ATyp: TMirType): Int64;
begin
  case ATyp of
    mtI8:  Result := AValue and $FF;
    mtI16: Result := AValue and $FFFF;
    mtI32: Result := AValue and $FFFFFFFF;
  else
    Result := AValue;
  end;
end;

function SignExtended(AValue: Int64; AFrom: TMirType): Int64;
begin
  Result := Masked(AValue, AFrom);
  case AFrom of
    mtI8:  if Result >= $80 then Result := Result - $100;
    mtI16: if Result >= $8000 then Result := Result - $10000;
    mtI32: if Result >= $80000000 then Result := Result - $100000000;
  end;
end;

function IsWhole(ATyp: TMirType): Boolean;
begin
  Result := ATyp in [mtI64, mtPtr];
end;

function IsIntLike(ATyp: TMirType): Boolean;
begin
  Result := ATyp in [mtI8, mtI16, mtI32, mtI64, mtPtr];
end;

const
  AVAIL_MAX = 48;

type
  { something computed or loaded earlier in the block, and what holds it }
  TAvail = record
    Key: string;
    IsConst: Boolean;
    Reg: Int;
    Value: Int64;
    Dep1, Dep2: Int;        { the registers the key reads, or -1 }
    Mem: Boolean;           { a place in memory }
    MKind: TMirAddrKind;
    MSym: string;
    MBase: Int;
    MLo, MHi: Int64;        { the bytes it covers, from its base }
    MPrivate: Boolean;      { a slot whose address nothing takes }
  end;

function MirCleanBlocks(AFunc: TMirFunction): Int;
var
  Defs: array of Int;
  GConst, LConst: array of Boolean;
  GVal, LVal: array of Int64;
  GCopy, LCopy: array of Int;
  LList: array of Int;          { the registers with a fact of this block }
  LCount: Int;
  Escapes: TStringList;         { the slots whose address is taken }
  Av: array of TAvail;
  AvCount: Int;
  N, B, J, K, R, I: Int;
  Blk: TMirBlock;
  X: TMirInstr;
  O: TMirOperand;
  Changed, Hit: Boolean;
  V: Int64;
  Key: string;
  E: TAvail;

  function Source(AReg: Int): Int;
  begin
    Result := AReg;
    if LCopy[Result] >= 0 then
      Result := LCopy[Result];
    if GCopy[Result] >= 0 then
      Result := GCopy[Result];
  end;

  function ConstOf(AOperand: TMirOperand; out AValue: Int64): Boolean;
  begin
    Result := True;
    if not AOperand.IsReg then
      AValue := AOperand.Value
    else if LConst[AOperand.Reg] then
      AValue := LVal[AOperand.Reg]
    else if GConst[AOperand.Reg] then
      AValue := GVal[AOperand.Reg]
    else
      Result := False;
  end;

  procedure Note(AReg: Int);
  begin
    LList[LCount] := AReg;
    Inc(LCount);
  end;

  procedure DropAvail(AIndex: Int);
  var
    M: Int;
  begin
    for M := AIndex to AvCount - 2 do
      Av[M] := Av[M + 1];
    Dec(AvCount);
  end;

  { the register is assigned: nothing known of it, or through it, holds }
  procedure Forget(AReg: Int);
  var
    M: Int;
  begin
    LConst[AReg] := False;
    LCopy[AReg] := -1;
    for M := 0 to LCount - 1 do
      if LCopy[LList[M]] = AReg then
        LCopy[LList[M]] := -1;
    M := 0;
    while M < AvCount do
      if ((not Av[M].IsConst) and (Av[M].Reg = AReg)) or (Av[M].Dep1 = AReg) or
         (Av[M].Dep2 = AReg) then
        DropAvail(M)
      else
        Inc(M);
  end;

  procedure AddAvail(const AEntry: TAvail);
  begin
    if AvCount = AVAIL_MAX then
      DropAvail(0);
    Av[AvCount] := AEntry;
    Inc(AvCount);
  end;

  function FindAvail(const AKey: string): Int;
  var
    M: Int;
  begin
    Result := -1;
    for M := 0 to AvCount - 1 do
      if Av[M].Key = AKey then
        Exit(M);
  end;

  function OperandKey(AOperand: TMirOperand): string;
  begin
    if AOperand.IsReg then
      Result := 'r' + IntToStr(AOperand.Reg)
    else
      Result := 'c' + IntToStr(AOperand.Value);
    Result := Result + ':' + IntToStr(Ord(AOperand.Typ));
  end;

  { the place a load or a store names; False for one not worth following }
  function Place(AInstr: TMirInstr; AAddrArg: Int; out AEntry: TAvail): Boolean;
  begin
    Result := False;
    AEntry.Mem := True;
    AEntry.IsConst := False;
    AEntry.Reg := -1;
    AEntry.Value := 0;
    AEntry.Dep1 := -1;
    AEntry.Dep2 := -1;
    AEntry.MKind := AInstr.Addr;
    AEntry.MSym := AInstr.Sym;
    AEntry.MBase := -1;
    AEntry.MLo := AInstr.Disp;
    AEntry.MHi := AInstr.Disp + MirTypeSize(AInstr.Typ);
    AEntry.MPrivate := (AInstr.Addr = makSlot) and (Escapes.IndexOf(AInstr.Sym) < 0);
    AEntry.Key := 'L' + IntToStr(Ord(AInstr.Typ)) + ':' + IntToStr(Ord(AInstr.Addr)) + ':' +
      IntToStr(AInstr.Disp) + ':';
    if AInstr.Addr = makReg then
    begin
      if not AInstr.Arg(AAddrArg).IsReg then
        Exit;
      AEntry.MBase := AInstr.Arg(AAddrArg).Reg;
      AEntry.Dep1 := AEntry.MBase;
      AEntry.Key := AEntry.Key + IntToStr(AEntry.MBase);
    end
    else
      AEntry.Key := AEntry.Key + AInstr.Sym;
    Result := True;
  end;

  { a store to APlace: what was known of the places it may overlap goes }
  procedure StoreKills(const APlace: TAvail);
  var
    M: Int;
    May: Boolean;
  begin
    M := 0;
    while M < AvCount do
    begin
      May := False;
      if Av[M].Mem then
      begin
        if (Av[M].MKind = APlace.MKind) and
           (((APlace.MKind = makReg) and (Av[M].MBase = APlace.MBase)) or
            ((APlace.MKind <> makReg) and (Av[M].MSym = APlace.MSym))) then
          { the same base: the bytes say }
          May := (Av[M].MLo < APlace.MHi) and (APlace.MLo < Av[M].MHi)
        else if (Av[M].MKind <> makReg) and (APlace.MKind <> makReg) then
          { two slots, two symbols, or one of each }
          May := False
        else if Av[M].MKind = makSlot then
          May := not Av[M].MPrivate
        else if APlace.MKind = makSlot then
          May := not APlace.MPrivate
        else
          May := True;
      end;
      if May then
        DropAvail(M)
      else
        Inc(M);
    end;
  end;

  procedure CallKills();
  var
    M: Int;
  begin
    M := 0;
    while M < AvCount do
      if Av[M].Mem and not Av[M].MPrivate then
        DropAvail(M)
      else
        Inc(M);
  end;

  procedure MakeCopyOfConst(AInstr: TMirInstr; AValue: Int64);
  var
    P: TMirOperand;
  begin
    AInstr.Op := moCopy;
    AInstr.Args.Clear();
    AInstr.Addr := makReg;
    AInstr.Disp := 0;
    AInstr.Sym := '';
    P := TMirOperand.Create();
    P.IsReg := False;
    P.Typ := AInstr.Typ;
    P.Value := AValue;
    AInstr.Args.Add(P);
    Inc(Result);
  end;

  procedure MakeCopyOfReg(AInstr: TMirInstr; AReg: Int);
  var
    P: TMirOperand;
  begin
    AInstr.Op := moCopy;
    AInstr.Args.Clear();
    AInstr.Addr := makReg;
    AInstr.Disp := 0;
    AInstr.Sym := '';
    P := TMirOperand.Create();
    P.IsReg := True;
    P.Typ := AInstr.Typ;
    P.Reg := AReg;
    AInstr.Args.Add(P);
    Inc(Result);
  end;

  { may operand AIndex of AInstr be written as a constant }
  function TakesConst(AInstr: TMirInstr; AIndex: Int): Boolean;
  begin
    if MirIsIntBinary(AInstr.Op) then
      Exit(True);
    case AInstr.Op of
      moCopy, moICmp, moRet, moCondBr, moCall, moSExt, moZExt, moTrunc, moBitcast:
        Result := True;
      moStore:
        Result := AIndex = 0;
      moCallInd:
        Result := AIndex > 0;
    else
      Result := False;
    end;
  end;

  { an operation on two constants, as the machine computes it; False for
    one left to the machine }
  function Folded(AInstr: TMirInstr; A, B2: Int64; out AValue: Int64): Boolean;
  begin
    Result := True;
    case AInstr.Op of
      moAdd: AValue := A + B2;
      moSub: AValue := A - B2;
      moMul: AValue := A * B2;
      moAnd: AValue := A and B2;
      moOr:  AValue := A or B2;
      moXor: AValue := A xor B2;
    else
      Result := False;
    end;
    if Result then
      AValue := Masked(AValue, AInstr.Typ);
  end;

begin
  Result := 0;
  N := AFunc.RegCount;
  SetLength(Defs, N);
  SetLength(GConst, N);
  SetLength(LConst, N);
  SetLength(GVal, N);
  SetLength(LVal, N);
  SetLength(GCopy, N);
  SetLength(LCopy, N);
  SetLength(Av, AVAIL_MAX);
  for R := 0 to N - 1 do
  begin
    Defs[R] := 0;
    GConst[R] := False;
    LConst[R] := False;
    GCopy[R] := -1;
    LCopy[R] := -1;
  end;
  Escapes := TStringList.Create();
  for K := 0 to AFunc.Params.Count - 1 do
  begin
    R := TMirParam(AFunc.Params.Items[K]).Reg;
    Inc(Defs[R]);
  end;
  I := 0;
  for B := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(B);
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      X := Blk.Instr(J);
      Inc(I);
      if X.Dest >= 0 then
        Inc(Defs[X.Dest]);
      if (X.Op in [moSlotAddr, moTry]) and (Escapes.IndexOf(X.Sym) < 0) then
        Escapes.Add(X.Sym);
    end;
  end;
  SetLength(LList, I + 1);
  { the registers assigned once: a constant, or a copy of another such }
  repeat
    Changed := False;
    for B := 0 to AFunc.Blocks.Count - 1 do
    begin
      Blk := AFunc.Block(B);
      for J := 0 to Blk.Instrs.Count - 1 do
      begin
        X := Blk.Instr(J);
        if (X.Op <> moCopy) or (X.Dest < 0) or (Defs[X.Dest] <> 1) or GConst[X.Dest] or
           (GCopy[X.Dest] >= 0) or not IsIntLike(X.Typ) then
          Continue;
        O := X.Arg(0);
        if not O.IsReg then
        begin
          GConst[X.Dest] := True;
          GVal[X.Dest] := Masked(O.Value, X.Typ);
          Changed := True;
        end
        else if (O.Typ = X.Typ) and (O.Reg <> X.Dest) and (Defs[O.Reg] = 1) then
        begin
          if GConst[O.Reg] then
          begin
            GConst[X.Dest] := True;
            GVal[X.Dest] := GVal[O.Reg];
          end
          else if GCopy[O.Reg] >= 0 then
            GCopy[X.Dest] := GCopy[O.Reg]
          else
            GCopy[X.Dest] := O.Reg;
          Changed := True;
        end;
      end;
    end;
  until not Changed;
  for B := 0 to AFunc.Blocks.Count - 1 do
  begin
    Blk := AFunc.Block(B);
    for K := 0 to LCount - 1 do
    begin
      LConst[LList[K]] := False;
      LCopy[LList[K]] := -1;
    end;
    LCount := 0;
    AvCount := 0;
    for J := 0 to Blk.Instrs.Count - 1 do
    begin
      X := Blk.Instr(J);
      { what it reads }
      for K := 0 to X.Args.Count - 1 do
      begin
        O := X.Arg(K);
        if not O.IsReg then
          Continue;
        R := Source(O.Reg);
        if R <> O.Reg then
        begin
          O.Reg := R;
          Inc(Result);
        end;
        if IsIntLike(O.Typ) and TakesConst(X, K) and ConstOf(O, V) then
        begin
          O.IsReg := False;
          O.Value := V;
          O.Reg := 0;
          Inc(Result);
        end;
      end;
      { what it computes }
      Hit := False;
      if (X.Dest >= 0) and IsIntLike(X.Typ) then
      begin
        if (X.Op in [moSExt, moZExt, moTrunc, moBitcast]) and (not X.Arg(0).IsReg) and
           IsIntLike(X.Arg(0).Typ) then
        begin
          V := X.Arg(0).Value;
          case X.Op of
            moSExt: V := SignExtended(V, X.Arg(0).Typ);
            moZExt: V := Masked(V, X.Arg(0).Typ);
          end;
          MakeCopyOfConst(X, Masked(V, X.Typ));
        end
        else if MirIsIntBinary(X.Op) and (not X.Arg(0).IsReg) and (not X.Arg(1).IsReg) and
                IsIntLike(X.Arg(0).Typ) and IsIntLike(X.Arg(1).Typ) and
                Folded(X, X.Arg(0).Value, X.Arg(1).Value, V) then
          MakeCopyOfConst(X, V)
        else if (X.Op in [moAdd, moSub, moOr, moXor, moShl, moLShr, moAShr]) and
                X.Arg(0).IsReg and (not X.Arg(1).IsReg) and (X.Arg(1).Value = 0) and
                (X.Arg(0).Typ = X.Typ) and IsWhole(X.Typ) then
          MakeCopyOfReg(X, X.Arg(0).Reg);
      end;
      if (X.Dest >= 0) and
         (MirIsIntBinary(X.Op) or (X.Op in [moICmp, moSExt, moZExt, moTrunc, moBitcast])) then
      begin
        { made before, on the same operands? }
        Key := 'P' + IntToStr(Ord(X.Op)) + ':' + IntToStr(Ord(X.Typ)) + ':' +
          IntToStr(Ord(X.Cond));
        E.Dep1 := -1;
        E.Dep2 := -1;
        for K := 0 to X.Args.Count - 1 do
        begin
          Key := Key + ',' + OperandKey(X.Arg(K));
          if X.Arg(K).IsReg then
          begin
            if E.Dep1 < 0 then
              E.Dep1 := X.Arg(K).Reg
            else
              E.Dep2 := X.Arg(K).Reg;
          end;
        end;
        I := FindAvail(Key);
        if I >= 0 then
        begin
          R := Av[I].Reg;
          MakeCopyOfReg(X, R);
        end
        else if (E.Dep1 <> X.Dest) and (E.Dep2 <> X.Dest) and (X.Args.Count <= 2) then
        begin
          Hit := True;      { to be added once the register is forgotten }
          E.Key := Key;
          E.IsConst := False;
          E.Reg := X.Dest;
          E.Value := 0;
          E.Mem := False;
          E.MPrivate := False;
        end;
      end
      else if (X.Op = moLoad) and (X.Typ <> mtF32) then
      begin
        if Place(X, 0, E) then
        begin
          I := FindAvail(E.Key);
          if I >= 0 then
          begin
            if Av[I].IsConst then
              MakeCopyOfConst(X, Av[I].Value)
            else
            begin
              R := Av[I].Reg;
              MakeCopyOfReg(X, R);
            end;
          end
          else if E.Dep1 <> X.Dest then
          begin
            Hit := True;
            E.Reg := X.Dest;
          end;
        end;
      end
      else if X.Op = moStore then
      begin
        if X.Addr = makReg then
          K := 1
        else
          K := 0;
        if Place(X, K, E) then
        begin
          StoreKills(E);
          O := X.Arg(0);
          if not O.IsReg then
          begin
            if IsIntLike(X.Typ) then
            begin
              E.IsConst := True;
              E.Value := Masked(O.Value, X.Typ);
              AddAvail(E);
            end;
          end
          else if X.Typ in [mtI64, mtPtr, mtF64] then
          begin
            E.Reg := O.Reg;
            E.Dep2 := O.Reg;
            AddAvail(E);
          end;
        end
        else
          CallKills();
      end
      else if X.Op in [moCall, moCallInd, moRetain, moRelease] then
        CallKills();
      { what it assigns }
      if X.Dest >= 0 then
      begin
        Forget(X.Dest);
        if Hit then
          AddAvail(E);
        if (X.Op = moCopy) and IsIntLike(X.Typ) then
        begin
          O := X.Arg(0);
          if not O.IsReg then
          begin
            LConst[X.Dest] := True;
            LVal[X.Dest] := Masked(O.Value, X.Typ);
            Note(X.Dest);
          end
          else if (Defs[X.Dest] = 1) and (O.Typ = X.Typ) and (O.Reg <> X.Dest) then
          begin
            LCopy[X.Dest] := O.Reg;
            Note(X.Dest);
          end;
        end;
      end;
    end;
  end;
  Escapes.Free();
end;

procedure MirOptimise(AFunc: TMirFunction);
begin
  MirFoldAddresses(AFunc);
  MirDropDeadValues(AFunc);
  if MirCleanBlocks(AFunc) > 0 then
  begin
    MirCleanBlocks(AFunc);
    MirFoldAddresses(AFunc);
    MirDropDeadValues(AFunc);
  end;
end;

function MirDropDeadValues(AFunc: TMirFunction): Int;
var
  Reads: array of Int;
  N, B, J, K, R: Int;
  Blk: TMirBlock;
  X: TMirInstr;
  Changed: Boolean;
begin
  Result := 0;
  N := AFunc.RegCount;
  SetLength(Reads, N);
  repeat
    Changed := False;
    for R := 0 to N - 1 do
      Reads[R] := 0;
    for B := 0 to AFunc.Blocks.Count - 1 do
    begin
      Blk := AFunc.Block(B);
      for J := 0 to Blk.Instrs.Count - 1 do
      begin
        X := Blk.Instr(J);
        for K := 0 to X.Args.Count - 1 do
          if X.Arg(K).IsReg then
          begin
            R := X.Arg(K).Reg;
            Inc(Reads[R]);
          end;
      end;
    end;
    for B := 0 to AFunc.Blocks.Count - 1 do
    begin
      Blk := AFunc.Block(B);
      J := 0;
      while J < Blk.Instrs.Count do
      begin
        X := Blk.Instr(J);
        if (X.Dest >= 0) and (Reads[X.Dest] = 0) and
           (X.Op in [moSlotAddr, moSymAddr, moTlsAddr, moCopy, moAdd, moSub, moMul, moAnd, moOr,
                     moXor, moShl, moLShr, moAShr, moICmp, moSExt, moZExt, moTrunc,
                     moBitcast]) then
        begin
          Blk.Instrs.Delete(J);
          Inc(Result);
          Changed := True;
        end
        else
          Inc(J);
      end;
    end;
  until not Changed;
end;

initialization
  MirOpt := False;

end.
