{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.parse;

{ Reads the IR's textual form (described in mir.instr).  Used by the tests,
  which state the IR they expect or feed as text.  A ';' starts a comment.
  It checks syntax only; mir.verify checks that the result makes sense. }

interface

uses
  Classes, SysUtils, contnrs, mir.types, mir.instr;

type
  EMirParseError = class(Exception);

{ The caller owns the result. }
function ParseMirModule(const AText: string): TMirModule;

implementation

type
  TMirParser = class
  private
    FLines: TStringList;
    FLine: Int;
    FTok: TStringList;
    FPos: Int;
    FFunc: TMirFunction;
    FBlock: TMirBlock;
    procedure Error(const AMsg: string);
    procedure Tokenise(const ALine: string);
    function AtEnd: Boolean;
    function Peek: string;
    function Next: string;
    procedure Expect(const AToken: string);
    procedure ExpectEnd;
    function ParseType: TMirType;
    function ParseInt(const AToken: string): Int64;
    function ParseReg(const AToken: string): Int;
    function ParseName(const APrefix: string): string;
    function ParseOperand(ATyp: TMirType): TMirOperand;
    procedure ParseAddress(AInstr: TMirInstr);
    procedure ParseDisp(AInstr: TMirInstr);
    procedure ParseTypedArgs(AInstr: TMirInstr);
    procedure ParseHeader;
    procedure ParseSlot;
    procedure ParseInstr;
  public
    constructor Create(const AText: string);
    destructor Destroy; override;
    function Parse: TMirModule;
  end;

function IsDelim(const C: string): Boolean;
begin
  Result := (C = ' ') or (C = #9) or (C = '(') or (C = ')') or (C = ',') or
    (C = ':') or (C = '=') or (C = '{') or (C = '}') or (C = ';');
end;

constructor TMirParser.Create(const AText: string);
begin
  FLines := TStringList.Create();
  FLines.Text := AText;
  FTok := TStringList.Create();
  FLine := 0;
end;

destructor TMirParser.Destroy;
begin
  FTok.Free();
  FLines.Free();
  inherited Destroy();
end;

procedure TMirParser.Error(const AMsg: string);
begin
  raise EMirParseError.Create('line ' + IntToStr(FLine + 1) + ': ' + AMsg);
end;

procedure TMirParser.Tokenise(const ALine: string);
var
  I, Start: Int;
  C: string;
begin
  FTok.Clear();
  FPos := 0;
  I := 0;
  while I < Length(ALine) do
  begin
    C := Copy(ALine, I, 1);
    if C = ';' then
      break;
    if (C = ' ') or (C = #9) or (C = #13) then
      Inc(I)
    else if IsDelim(C) then
    begin
      FTok.Add(C);
      Inc(I);
    end
    else
    begin
      Start := I;
      while (I < Length(ALine)) and (not IsDelim(Copy(ALine, I, 1))) and
            (Copy(ALine, I, 1) <> #13) do
        Inc(I);
      FTok.Add(Copy(ALine, Start, I - Start));
    end;
  end;
end;

function TMirParser.AtEnd: Boolean;
begin
  Result := FPos >= FTok.Count;
end;

function TMirParser.Peek: string;
begin
  if AtEnd() then
    Result := ''
  else
    Result := FTok.Strings[FPos];
end;

function TMirParser.Next: string;
begin
  if AtEnd() then
    Error('unexpected end of line');
  Result := FTok.Strings[FPos];
  Inc(FPos);
end;

procedure TMirParser.Expect(const AToken: string);
var
  T: string;
begin
  if AtEnd() then
    Error('expected ''' + AToken + ''' but the line ends');
  T := Next();
  if T <> AToken then
    Error('expected ''' + AToken + ''' but found ''' + T + '''');
end;

procedure TMirParser.ExpectEnd;
begin
  if not AtEnd() then
    Error('unexpected ''' + Peek() + '''');
end;

function TMirParser.ParseType: TMirType;
var
  T: string;
begin
  T := Next();
  if not ParseMirType(T, Result) then
    Error('unknown type ''' + T + '''');
end;

function TMirParser.ParseInt(const AToken: string): Int64;
var
  I: Int;
  Neg: Boolean;
  D: string;
begin
  Result := 0;
  I := 0;
  Neg := Copy(AToken, 0, 1) = '-';
  if Neg then
    I := 1;
  if I >= Length(AToken) then
    Error('expected a number but found ''' + AToken + '''');
  while I < Length(AToken) do
  begin
    D := Copy(AToken, I, 1);
    if (D < '0') or (D > '9') then
      Error('expected a number but found ''' + AToken + '''');
    { Accumulate negatively so the lowest Int64 parses. }
    Result := Result * 10 - (Ord(AToken[I]) - 48);
    Inc(I);
  end;
  if not Neg then
    Result := -Result;
end;

function TMirParser.ParseReg(const AToken: string): Int;
begin
  if Copy(AToken, 0, 1) <> '%' then
    Error('expected a register but found ''' + AToken + '''');
  Result := Int(ParseInt(Copy(AToken, 1, Length(AToken))));
  if Result < 0 then
    Error('bad register ''' + AToken + '''');
  if Result >= FFunc.RegCount then
    FFunc.RegCount := Result + 1;
end;

function TMirParser.ParseName(const APrefix: string): string;
var
  T: string;
begin
  T := Next();
  if (Copy(T, 0, 1) <> APrefix) or (Length(T) < 2) then
    Error('expected a name starting with ''' + APrefix + ''' but found ''' + T + '''');
  Result := Copy(T, 1, Length(T));
end;

function TMirParser.ParseOperand(ATyp: TMirType): TMirOperand;
var
  T: string;
begin
  T := Next();
  Result := TMirOperand.Create();
  Result.Typ := ATyp;
  if Copy(T, 0, 1) = '%' then
  begin
    Result.IsReg := True;
    Result.Reg := ParseReg(T);
  end
  else
  begin
    Result.IsReg := False;
    Result.Value := ParseInt(T);
  end;
end;

(* operand | '$' slot | '@' symbol, then [',' displacement] *)
procedure TMirParser.ParseAddress(AInstr: TMirInstr);
var
  T: string;
begin
  T := Peek();
  if Copy(T, 0, 1) = '$' then
  begin
    AInstr.Addr := makSlot;
    AInstr.Sym := ParseName('$');
  end
  else if Copy(T, 0, 1) = '@' then
  begin
    AInstr.Addr := makSym;
    AInstr.Sym := ParseName('@');
  end
  else
    AInstr.Args.Add(ParseOperand(mtPtr));
  ParseDisp(AInstr);
end;

(* [',' displacement] *)
procedure TMirParser.ParseDisp(AInstr: TMirInstr);
begin
  if (not AtEnd()) and (Peek() = ',') then
  begin
    Expect(',');
    AInstr.Disp := ParseInt(Next());
  end;
end;

(* '(' [type operand {',' type operand}] ')' *)
procedure TMirParser.ParseTypedArgs(AInstr: TMirInstr);
var
  T: TMirType;
begin
  Expect('(');
  if Peek() <> ')' then
    repeat
      T := ParseType();
      AInstr.Args.Add(ParseOperand(T));
      if Peek() <> ',' then
        break;
      Next();
    until False;
  Expect(')');
end;

procedure TMirParser.ParseHeader;
var
  P: TMirParam;
begin
  Expect('func');
  FFunc := TMirFunction.Create(ParseName('@'), mtVoid);
  FBlock := nil;
  Expect('(');
  if Peek() <> ')' then
    repeat
      P := TMirParam.Create();
      FFunc.Params.Add(P);
      P.Reg := ParseReg(Next());
      Expect(':');
      P.Typ := ParseType();
      if Peek() <> ',' then
        break;
      Next();
    until False;
  Expect(')');
  Expect(':');
  FFunc.RetType := ParseType();
  Expect('{');
  ExpectEnd();
end;

procedure TMirParser.ParseSlot;
var
  S: TMirSlot;
begin
  Expect('slot');
  S := TMirSlot.Create();
  FFunc.Slots.Add(S);
  S.Name := ParseName('$');
  S.Size := Int(ParseInt(Next()));
  S.Align := Int(ParseInt(Next()));
  if (not AtEnd()) and (Peek() = 'managed') then
  begin
    Expect('managed');
    S.Managed := True;
    if not ParseMirArcKind(Next(), S.ArcKind) then
      Error('unknown kind of managed slot');
  end;
  if not AtEnd() then
  begin
    Expect('fields');
    while not AtEnd() do
    begin
      if S.Fields <> '' then
        S.Fields := S.Fields + ' ';
      S.Fields := S.Fields + Next();
      S.Fields := S.Fields + ' ' + IntToStr(ParseInt(Next()));
    end;
  end;
  ExpectEnd();
end;

procedure TMirParser.ParseInstr;
var
  I: TMirInstr;
  Dest: Int;
  T: string;
  Op: TMirOp;
  Src, T2: TMirType;
begin
  Dest := -1;
  if (FTok.Count > 1) and (FTok.Strings[1] = '=') then
  begin
    Dest := ParseReg(Next());
    Next();
  end;
  T := Next();
  if not ParseMirOp(T, Op) then
    Error('unknown instruction ''' + T + '''');
  if FBlock = nil then
    Error('instruction outside a block');
  I := TMirInstr.Create(Op);
  FBlock.Instrs.Add(I);
  I.Dest := Dest;
  if Op = moCopy then
  begin
    I.Typ := ParseType();
    I.Args.Add(ParseOperand(I.Typ));
  end
  else if MirIsIntBinary(Op) or MirIsFloatBinary(Op) then
  begin
    I.Typ := ParseType();
    I.Args.Add(ParseOperand(I.Typ));
    Expect(',');
    I.Args.Add(ParseOperand(I.Typ));
  end
  else if (Op = moICmp) or (Op = moFCmp) then
  begin
    T := Next();
    if not ParseMirCond(T, I.Cond) then
      Error('unknown condition ''' + T + '''');
    I.Typ := mtI8;
    Src := ParseType();
    I.Args.Add(ParseOperand(Src));
    Expect(',');
    I.Args.Add(ParseOperand(Src));
  end
  else if MirIsConversion(Op) then
  begin
    Src := ParseType();
    I.Args.Add(ParseOperand(Src));
    Expect('to');
    I.Typ := ParseType();
  end
  else
    case Op of
      moLoad:
        begin
          I.Typ := ParseType();
          Expect(',');
          ParseAddress(I);
        end;
      moStore:
        begin
          I.Typ := ParseType();
          I.Args.Add(ParseOperand(I.Typ));
          Expect(',');
          ParseAddress(I);
        end;
      moSlotAddr:
        begin
          I.Typ := mtPtr;
          I.Sym := ParseName('$');
          ParseDisp(I);
        end;
      moSymAddr:
        begin
          I.Typ := mtPtr;
          I.Sym := ParseName('@');
          ParseDisp(I);
        end;
      moTlsAddr:
        begin
          I.Typ := mtPtr;
          I.Sym := ParseName('@');
        end;
      moFConst:
        begin
          I.Typ := ParseType();
          I.Sym := Next();
        end;
      moCall:
        begin
          I.Typ := ParseType();
          I.Sym := ParseName('@');
          ParseTypedArgs(I);
        end;
      moCallInd:
        begin
          I.Typ := ParseType();
          I.Args.Add(ParseOperand(mtPtr));
          ParseTypedArgs(I);
        end;
      moRetain, moRelease:
        begin
          T := Next();
          if not ParseMirArcKind(T, I.ArcKind) then
            Error('unknown reference kind ''' + T + '''');
          I.Args.Add(ParseOperand(mtPtr));
        end;
      moLine:
        I.Args.Add(ParseOperand(mtI64));
      moBoundsCheck:
        begin
          I.Typ := ParseType();
          I.Args.Add(ParseOperand(I.Typ));
          Expect(',');
          I.Args.Add(ParseOperand(I.Typ));
        end;
      moBr:
        I.Target := Next();
      moCondBr:
        begin
          I.Args.Add(ParseOperand(mtI8));
          Expect(',');
          I.Target := Next();
          Expect(',');
          I.ElseTarget := Next();
        end;
      moTry:
        begin
          I.Sym := ParseName('$');
          Expect(',');
          I.Target := Next();
          Expect(',');
          I.ElseTarget := Next();
        end;
      moRet:
        begin
          I.Typ := ParseType();
          if I.Typ <> mtVoid then
            I.Args.Add(ParseOperand(I.Typ));
          if (I.Typ in [mtI64, mtF64]) and (not AtEnd()) and (Peek() = ',') then
          begin
            Next();
            { the second word's type, when it is not the first's }
            if ParseMirType(Peek(), T2) then
            begin
              Next();
              I.Args.Add(ParseOperand(T2));
            end
            else
              I.Args.Add(ParseOperand(I.Typ));
          end;
        end;
      moCallHi:
        if AtEnd() then
          I.Typ := mtI64
        else
          I.Typ := ParseType();
    else
      ;  { unreachable: nothing follows }
    end;
  ExpectEnd();
end;

function TMirParser.Parse: TMirModule;
begin
  Result := TMirModule.Create();
  FFunc := nil;
  while FLine < FLines.Count do
  begin
    Tokenise(FLines.Strings[FLine]);
    if FTok.Count > 0 then
    begin
      if FFunc = nil then
      begin
        ParseHeader();
        Result.Functions.Add(FFunc);
      end
      else if (FTok.Count = 1) and (FTok.Strings[0] = '}') then
        FFunc := nil
      else if FTok.Strings[0] = 'slot' then
        ParseSlot()
      else if (FTok.Count = 2) and (FTok.Strings[1] = ':') then
      begin
        FBlock := TMirBlock.Create(FTok.Strings[0]);
        FFunc.Blocks.Add(FBlock);
      end
      else
        ParseInstr();
    end;
    Inc(FLine);
  end;
  if FFunc <> nil then
    Error('function @' + FFunc.Name + ' is not closed with ''}''');
end;

function ParseMirModule(const AText: string): TMirModule;
var
  P: TMirParser;
begin
  P := TMirParser.Create(AText);
  try
    Result := P.Parse();
  finally
    P.Free();
  end;
end;

end.
