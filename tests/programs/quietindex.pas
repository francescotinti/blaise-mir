program quietindex;

{ An array indexed by something upstream counts as a call although it
  changes nothing: Length, Ord, a nested element.  The array is read at a
  different moment than upstream reads it, and nothing can tell. }

uses
  SysUtils;

type
  TKind = (kA, kB, kC);

  TItem = class
    FName: string;
    constructor Create(const AName: string);
  end;

  TL = class
    FRva: array of Int64;
    FStream: array of Int64;
    FDeps: array of Pointer;
    FNames: array of string;
    function Get(I: Int64): Int64;
    procedure Add(P: Pointer);
    procedure AddName(const S: string);
    function LastName(): string;
    function Outside(I: Int64): string;
  end;

var
  GItems: array[0..2] of TItem;

constructor TItem.Create(const AName: string);
begin
  FName := AName;
end;

function TL.Get(I: Int64): Int64;
begin
  Result := FRva[FStream[I]];
end;

procedure TL.Add(P: Pointer);
begin
  SetLength(FDeps, Length(FDeps) + 1);
  FDeps[Length(FDeps) - 1] := P;
end;

procedure TL.AddName(const S: string);
begin
  SetLength(FNames, Length(FNames) + 1);
  FNames[Length(FNames) - 1] := S + '!';
end;

function TL.LastName(): string;
begin
  Result := FNames[Length(FNames) - 1] + FNames[High(FNames)];
end;

function TL.Outside(I: Int64): string;
begin
  Result := 'in';
  try
    Result := IntToStr(FRva[FStream[I]]);
  except
    on E: Exception do
      Result := 'range';
  end;
end;

function Item(K: TKind): TItem;
begin
  Result := GItems[Ord(K)];
end;

procedure Put(K: TKind; D: TItem);
begin
  GItems[Ord(K)] := D;
end;

var
  L: TL;
  I: Int64;
  X: TItem;
begin
  L := TL.Create();
  SetLength(L.FRva, 4);
  SetLength(L.FStream, 4);
  for I := 0 to 3 do
  begin
    L.FRva[I] := 100 * I;
    L.FStream[I] := 3 - I;
  end;
  L.FStream[2] := 9;
  WriteLn(L.Get(0), ' ', L.Get(3), ' ', L.Outside(1), ' ', L.Outside(2), ' ', L.Outside(7));
  L.Add(L);
  L.Add(nil);
  L.Add(L);
  WriteLn(Length(L.FDeps), ' ', L.FDeps[0] = L.FDeps[2], ' ', L.FDeps[1] = nil);
  L.AddName('one');
  L.AddName('two');
  WriteLn(L.LastName());
  L.Free();
  Put(kA, TItem.Create('a'));
  Put(kC, TItem.Create('c'));
  X := TItem.Create('b');
  Put(kB, X);
  Put(kB, X);
  X := nil;
  WriteLn(Item(kA).FName, Item(kB).FName, Item(kC).FName);
  Put(kA, nil);
  Put(kB, nil);
  Put(kC, nil);
end.
