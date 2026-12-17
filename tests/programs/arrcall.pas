program arrcall;
uses SysUtils, Generics.Collections;
type
  TVal = record
    Kind: Int;
    Text: string;
  end;
  TInst = class
    Name: string;
    Fields: array of TVal;
    Nums: array of Int;
    destructor Destroy; override;
  end;
  THolder = class
    FList: TList<TInst>;
    FOne: TInst;
    constructor Create();
    function Pick(I: Int): TInst;
    function Fresh(const N: string): TInst;
    procedure Store(I, Slot: Int; const T: string);
    function Read(I, Slot: Int): string;
    procedure ReleaseAll();
    function Total(): Int;
  end;
destructor TInst.Destroy;
begin
  WriteLn('inst gone ', Name);
  inherited Destroy();
end;
constructor THolder.Create();
begin
  FList := TList<TInst>.Create();
end;
function THolder.Pick(I: Int): TInst;
begin
  Result := FList[I];
end;
function THolder.Fresh(const N: string): TInst;
begin
  Result := TInst.Create();
  Result.Name := N;
  SetLength(Result.Fields, 2);
  SetLength(Result.Nums, 3);
  Result.Nums[1] := 5;
end;
function Val(K: Int; const T: string): TVal;
begin
  Result.Kind := K;
  Result.Text := T;
end;
procedure THolder.Store(I, Slot: Int; const T: string);
begin
  Pick(I).Fields[Slot] := Val(Slot, T + '!');
  Pick(I).Nums[Slot] := Slot * 10;
  FList[I].Nums[Slot + 1] := 7;
end;
function THolder.Read(I, Slot: Int): string;
begin
  Result := Pick(I).Fields[Slot].Text + '/' + IntToStr(Pick(I).Nums[Slot]) + '/' +
    IntToStr(FList[I].Fields[Slot].Kind);
end;
procedure THolder.ReleaseAll();
var
  Index: Int;
begin
  for Index := 0 to FList.Count - 1 do
    SetLength(FList[Index].Fields, 0);
  FList.Clear();
end;
function THolder.Total(): Int;
var
  I: Int;
begin
  Result := Length(Fresh('t').Fields) + Length(Fresh('u').Nums) + Fresh('v').Nums[1];
  for I := 0 to FList.Count - 1 do
    Result := Result + Length(Pick(I).Fields) + High(FList[I].Nums);
end;
var
  H: THolder;
  A: TInst;
begin
  H := THolder.Create();
  A := H.Fresh('a');
  H.FList.Add(A);
  A := H.Fresh('b');
  H.FList.Add(A);
  A := nil;
  H.Store(0, 1, 'x');
  H.Store(1, 0, 'y');
  WriteLn(H.Read(0, 1), ' ', H.Read(1, 0), ' ', H.Read(0, 0));
  WriteLn(H.Total());
  H.Fresh('w').Fields[1] := Val(9, 'lost');
  H.Fresh('n').Nums[2] := 4;
  WriteLn('before release');
  H.ReleaseAll();
  WriteLn('end');
end.
