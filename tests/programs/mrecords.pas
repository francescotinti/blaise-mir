program mrecords;
{ Records with counted fields as locals, as parameters by value, copied
  whole, and as results that come back through the caller's buffer. }

uses
  SysUtils, Classes;

type
  TRef = record
    UnitName: string;
    TypeName: string;
  end;
  TEntry = record
    Id: Int64;
    Name: string;
    Items: TStringList;
    Tags: array of Int64;
  end;
  TKeeper = class
  private
    FRef: TRef;
    FLast: TRef;
  public
    procedure Take(const AUnit, AName: string);
    function Give(): TRef;
    function Text(): string;
  end;

var
  GRef: TRef;

function Make(const AUnit, AName: string): TRef;
begin
  Result.UnitName := AUnit;
  Result.TypeName := AName;
end;

function Join(ARef: TRef): string;
begin
  ARef.UnitName := ARef.UnitName + '!';
  Result := ARef.UnitName + '.' + ARef.TypeName;
end;

function JoinC(const ARef: TRef): string;
begin
  Result := ARef.UnitName + ':' + ARef.TypeName;
end;

function Local(const A: string): string;
var
  R: TRef;
begin
  R.UnitName := A;
  R.TypeName := A + A;
  Result := R.TypeName + R.UnitName;
end;

function Copies(const A: string): string;
var
  R, S: TRef;
begin
  R := Make(A, 'x' + A);
  S := R;
  S.TypeName := S.TypeName + '2';
  Result := Join(S) + ' ' + JoinC(R) + ' ' + JoinC(S);
end;

function Twice(const A: string): TRef;
begin
  Result := Make(A, A);
  Result := Make(Result.TypeName + '+', A);
end;

function Entry(AId: Int64): TEntry;
begin
  Result.Id := AId;
  Result.Name := 'e' + IntToStr(AId);
  Result.Items := TStringList.Create();
  Result.Items.Add(Result.Name);
  SetLength(Result.Tags, 2);
  Result.Tags[1] := AId * 2;
end;

function Describe(AEntry: TEntry): string;
begin
  Result := AEntry.Name + '/' + IntToStr(AEntry.Items.Count) + '/' +
    IntToStr(AEntry.Tags[1]);
end;

function Entries(): string;
var
  E, F: TEntry;
begin
  E := Entry(4);
  F := E;
  E := Entry(5);
  Result := Describe(E) + ' ' + Describe(F);
end;

procedure TKeeper.Take(const AUnit, AName: string);
begin
  FRef := Make(AUnit, AName);
  FLast := FRef;
end;

function TKeeper.Give(): TRef;
begin
  Result := FRef;
end;

function TKeeper.Text(): string;
var
  R: TRef;
begin
  R := Give();
  Result := JoinC(R) + ' ' + JoinC(FLast);
end;

procedure IntoVar(var ARef: TRef; const A: string);
begin
  ARef := Make(A, 'v');
  ARef := Make(ARef.UnitName + A, 'w');
end;

procedure Globals();
begin
  GRef := Make('g', 'one');
  GRef := Make(GRef.TypeName, 'two');
end;

function Fails(ARef: TRef; ALimit: Int64): string;
var
  L: TRef;
begin
  L := ARef;
  L.TypeName := L.TypeName + IntToStr(ALimit);
  if ALimit > 2 then
    raise Exception.Create('limit ' + L.TypeName);
  Result := L.TypeName;
end;

function Caught(): string;
var
  R: TRef;
  I: Int64;
begin
  R := Make('u', 't');
  Result := '';
  for I := 1 to 4 do
    try
      Result := Result + Fails(R, I) + ' ';
    except
      on E: Exception do
        Result := Result + '[' + E.Message + '] ';
    end;
end;

function Looping(ACount: Int64): Int64;
var
  R: TRef;
  I: Int64;
begin
  Result := 0;
  for I := 1 to ACount do
  begin
    R := Make('u' + IntToStr(I), 'n');
    R := Make(R.UnitName, R.UnitName);
    Result := Result + Length(Join(R));
  end;
end;

function AsValues(ACount: Int64): string;
var
  I: Int64;
  K: TKeeper;
begin
  Result := Join(Make('a', 'b')) + ' ' + JoinC(Make('c', 'd')) + ' ' + Make('e', 'f').TypeName;
  K := TKeeper.Create();
  K.Take('k', 'l');
  for I := 1 to ACount do
    if Length(Make('m', IntToStr(I)).TypeName) > 1 then
      Result := Result + ' ' + K.Give().UnitName + Describe(Entry(I))
    else if I = 3 then
      Result := Result + ' -'
    else
      Result := Result + ' ' + Twice(IntToStr(I)).UnitName;
  K.Free();
end;

{ Upstream never releases the record of the condition when the statement is
  left by a jump: this routine stays upstream's, and loses a block in both
  builds. }
function Skips(ACount: Int64): string;
var
  I: Int64;
begin
  Result := '';
  for I := 1 to ACount do
    if Length(Make('m', IntToStr(I)).TypeName) > 1 then
      Result := Result + 'a'
    else if I = 2 then
      Continue
    else
      Result := Result + 'b';
end;

function Leaves(AEarly: Boolean): string;
begin
  if AEarly then
    Exit(JoinC(Make('early', 'out')));
  try
    Result := Fails(Make('late', 'r'), 9);
  except
    on E: Exception do
      Result := E.Message + JoinC(Make('x', 'y'));
  end;
end;

var
  K: TKeeper;
  V: TRef;
begin
  WriteLn(AsValues(12));
  WriteLn(Skips(3));
  WriteLn(Leaves(True), ' ', Leaves(False));
  WriteLn(Local('a'));
  WriteLn(Copies('u'));
  WriteLn(JoinC(Twice('q')));
  WriteLn(Entries());
  K := TKeeper.Create();
  K.Take('unit', 'name');
  WriteLn(K.Text());
  K.Take('other', 'thing');
  WriteLn(K.Text());
  K.Free();
  IntoVar(V, 'z');
  WriteLn(JoinC(V));
  Globals();
  WriteLn(JoinC(GRef));
  WriteLn(Caught());
  WriteLn(Looping(50));
end.
