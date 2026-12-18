program arcpairs;

{ References held while a call runs, on objects a variable of the routine
  already keeps: the destructors say when each object goes. }

uses
  SysUtils;

type
  TNode = class
  public
    Name: string;
    Next: TNode;
    constructor Create(const AName: string);
    destructor Destroy; override;
    function Size(): Int;
    function Tail(): TNode;
    procedure Fail();
  end;

  TPair = record
    A: TNode;
    B: TNode;
  end;

var
  Shared: TNode;

constructor TNode.Create(const AName: string);
begin
  Name := AName;
  WriteLn('made ', Name);
end;

destructor TNode.Destroy;
begin
  WriteLn('gone ', Name);
  inherited Destroy();
end;

function TNode.Size(): Int;
begin
  Result := Length(Name);
  if Next <> nil then
    Result := Result + Next.Size();
end;

function TNode.Tail(): TNode;
begin
  Result := Self;
  while Result.Next <> nil do
    Result := Result.Next;
end;

procedure TNode.Fail();
begin
  raise Exception.Create('fail in ' + Name);
end;

function Measure(AObj: TObject): Int;
begin
  { the parameter, cast, is the receiver }
  Result := TNode(AObj).Size();
  Result := Result + TNode(AObj).Tail().Size();
end;

procedure Locals();
var
  N, M: TNode;
  P: TPair;
begin
  N := TNode.Create('n');
  N.Next := TNode.Create('n2');
  WriteLn('size ', N.Size(), ' tail ', N.Tail().Name);
  M := N;
  WriteLn('same ', M.Size());
  N := nil;
  WriteLn('after n ', M.Size());
  P.A := M;
  P.B := TNode.Create('pb');
  WriteLn('pair ', P.A.Size() + P.B.Size(), ' ', Measure(P.A));
  M := nil;
  WriteLn('after m ', P.A.Tail().Name);
end;

procedure Raises();
var
  N: TNode;
begin
  N := TNode.Create('r');
  try
    N.Fail();
  except
    on E: Exception do
      WriteLn('caught ', E.Message, ' ', N.Size());
  end;
  WriteLn('still ', N.Name);
end;

procedure RaisesOut();
var
  N: TNode;
begin
  N := TNode.Create('out');
  N.Fail();
  WriteLn('not here');
end;

procedure Reassigns();
var
  N: TNode;
begin
  N := TNode.Create('first');
  Shared := N;
  { the receiver's variable is written while its method runs elsewhere }
  N := TNode.Create('second');
  WriteLn('sizes ', Shared.Size(), ' ', N.Size());
  Shared := nil;
  WriteLn('first is gone, second stays: ', N.Name);
end;

procedure Run();
begin
  Locals();
  Raises();
  try
    RaisesOut();
  except
    on E: Exception do
      WriteLn('outside: ', E.Message);
  end;
  Reassigns();
  WriteLn('done');
end;

begin
  Run();
end.
