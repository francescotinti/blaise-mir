program Globals;

{ Module-level variables through the IR: read, written, with a string's and
  an object's reference counting, Inc and Dec, passed by reference, records.
  GShared is declared here; Counter lives in a unit of the standard library
  set only through the program's own routines. }

uses
  SysUtils;

type
  TNode = class
  public
    FId: Int;
    destructor Destroy; override;
  end;

  TPair = record
    A, B: Int;
  end;

var
  GCount: Int;
  GSmall: Int16;
  GByte: UInt8;
  GFlag: Boolean;
  GName: string;
  GNode: TNode;
  GPair: TPair;
  GOther: TPair;

destructor TNode.Destroy;
begin
  WriteLn('  gone ', FId);
end;

function MakeNode(AId: Int): TNode;
begin
  Result := TNode.Create();
  Result.FId := AId;
end;

procedure Twice(var N: Int);
begin
  N := N * 2;
end;

procedure Rename(var S: string; N: Int);
begin
  S := S + IntToStr(N);
end;

procedure SetAll(N: Int; const S: string);
begin
  GCount := N;
  GSmall := N;
  GByte := N;
  GFlag := N > 3;
  GName := S;
  GName := GName + '/' + S;
  GNode := MakeNode(N);
  GPair.A := N;
  GPair.B := N + 1;
  GOther := GPair;
end;

procedure Step;
begin
  Inc(GCount);
  Dec(GSmall, 40000);
  Inc(GByte, 250);
  Twice(GCount);
  Rename(GName, GCount);
  GFlag := not GFlag;
  Inc(GOther.B, GPair.A);
end;

function Total: Int;
begin
  Result := GCount + GSmall + GByte + Length(GName) + GPair.A + GPair.B + GOther.B;
  if GFlag then
    Result := -Result;
  if GNode <> nil then
    Result := Result + GNode.FId * 1000;
end;

procedure Replace(N: Int);
begin
  GNode := MakeNode(N);
  GNode := GNode;
  GName := '';
end;

procedure Clear;
begin
  GNode := nil;
  GName := '';
end;

begin
  SetAll(5, 'five');
  WriteLn(Total(), ' ', GName);
  Step();
  Step();
  WriteLn(Total(), ' ', GName, ' ', GSmall, ' ', GByte);
  Replace(9);
  WriteLn(Total());
  SetAll(2, 'two');
  WriteLn(Total(), ' ', GName);
  Clear();
  WriteLn('end');
end.
