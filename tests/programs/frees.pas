program Frees;

{ Free on a field of another object and on a var parameter, and a call's
  result stored in a field that keeps no reference: upstream stores it and
  gives the reference back. }

type
  TLeaf = class
  public
    FId: Int;
    destructor Destroy; override;
  end;

  TBranch = class
  public
    FLeaf: TLeaf;
    FSpare: TLeaf;
    [Unretained] FSeen: TLeaf;
    FNext: TBranch;
    FKeep: TLeaf;
    FCount: Int;
    function Count: Int;
    procedure Touch(N: Int);
    destructor Destroy; override;
  end;

var
  Log: string;
  Keeper: TBranch;

destructor TLeaf.Destroy;
begin
  Log := Log + ' -' + IntToStr(FId);
end;

destructor TBranch.Destroy;
begin
  Log := Log + ' ~';
end;

function TBranch.Count: Int;
begin
  Result := FCount;
end;

procedure TBranch.Touch(N: Int);
begin
  FCount := FCount + N;
end;

function MakeLeaf(AId: Int): TLeaf;
begin
  Result := TLeaf.Create();
  Result.FId := AId;
end;

{ a leaf something else keeps alive }
function KeptLeaf(AId: Int): TLeaf;
begin
  Keeper.FKeep := MakeLeaf(AId);
  Result := Keeper.FKeep;
end;

procedure DropLeaf(B: TBranch);
begin
  B.FLeaf.Free();
end;

procedure DropDeep(B: TBranch);
begin
  B.FNext.FLeaf.Free();
  B.FNext.FSpare.Free();
end;

procedure DropVar(var L: TLeaf);
begin
  L.Free();
end;

{ a method called on an object reached through a var parameter }
function Swap(var B: TBranch; AId: Int): Int;
begin
  Result := B.Count();
  B.FLeaf.Free();
  B.FLeaf := MakeLeaf(AId);
  B.Touch(AId);
  Result := Result + B.Count();
end;

procedure Glance(B: TBranch; AId: Int);
begin
  B.FSeen := KeptLeaf(AId);
end;

function Build(AId: Int): TBranch;
begin
  Result := TBranch.Create();
  Result.FLeaf.Free();
  Result.FLeaf := MakeLeaf(AId);
  Result.FSpare := MakeLeaf(AId + 1);
  Result.FLeaf.Free();
  Result.FLeaf := MakeLeaf(AId + 2);
end;

function Run(N: Int): Int;
var
  B: TBranch;
  L: TLeaf;
begin
  B := Build(N);
  B.FNext := Build(N + 10);
  DropLeaf(B);
  DropLeaf(B);
  DropDeep(B);
  L := MakeLeaf(N + 20);
  DropVar(L);
  DropVar(L);
  DropVar(B.FSpare);
  Glance(B, N + 30);
  Result := B.FSeen.FId;
  Glance(B, N + 40);
  Result := Result + B.FSeen.FId + Swap(B, N + 50) + Swap(B.FNext, N + 60);
  B.FNext.Free();
  B.Free();
end;

begin
  Keeper := TBranch.Create();
  WriteLn(Run(1), Log);
  Log := '';
  WriteLn(Run(100), Log);
  Keeper.Free();
  WriteLn(Log);
end.
