program genstatics;
uses SysUtils;
type
  TW = class
    N: Int64;
    destructor Destroy(); override;
  end;
  TPair = record
    Name: string;
    K: Int64;
  end;
  TBox<T> = class
    static var Last: string;
    static var Count: Int64;
    static var Obj: TW;
    static var Items: array of string;
    static var P: TPair;
    V: T;
    procedure Put(AV: T; const ATag: string);
  end;
destructor TW.Destroy();
begin
  WriteLn('gone ', N);
end;
procedure TBox<T>.Put(AV: T; const ATag: string);
begin
  V := AV;
  Last := ATag + IntToStr(Count);
  Count := Count + 1;
  if Obj = nil then
  begin
    Obj := TW.Create();
    Obj.N := Count * 10;
  end;
  SetLength(Items, Count);
  Items[Count - 1] := Last;
  P.Name := 'p' + ATag;
  P.K := Count;
end;
var
  A: TBox<Int64>;
  B: TBox<string>;
begin
  A := TBox<Int64>.Create();
  B := TBox<string>.Create();
  A.Put(1, 'a');
  A.Put(2, 'b');
  B.Put('x', 'c');
  WriteLn(TBox<Int64>.Last, ' ', TBox<Int64>.Count, ' ', TBox<string>.Last, ' ', TBox<string>.Count);
  WriteLn(Length(TBox<Int64>.Items), ' ', TBox<Int64>.P.Name, ' ', TBox<string>.P.Name);
end.
