program procvals;

{ Values that hold a routine's address: parameters, locals, module-level
  variables; calls through them; @Routine; a cast from a pointer. }

uses
  SysUtils, Classes;

type
  TCompare = function(const A: string; const B: string): Int32;
  TMake = function: Pointer;
  TName = function(N: Int64): string;
  TNote = procedure(const S: string);
  TEmit = procedure(const ALine: string) of object;
  TAsk = function(N: Int64): string of object;

  TSink = class
  public
    FCount: Int64;
    FTag: string;
    procedure Emit(const ALine: string);
    procedure Loud(const ALine: string); virtual;
    function Ask(N: Int64): string;
    procedure Twice(const ALine: string; AEmit: TEmit);
    procedure Pass(const ALine: string; AEmit: TEmit);
    function Asked(AAsk: TAsk; N: Int64): string;
    procedure Run();
  end;

  TLoudSink = class(TSink)
  public
    procedure Loud(const ALine: string); override;
  end;

var
  GTotal: Int64;
  GNote: TNote;
  GTable: array[0..1] of Pointer;

procedure TSink.Emit(const ALine: string);
begin
  FCount := FCount + Length(ALine);
  FTag := FTag + ALine;
end;

procedure TSink.Loud(const ALine: string);
begin
  FCount := FCount + 100;
end;

procedure TLoudSink.Loud(const ALine: string);
begin
  FCount := FCount + 1000 + Length(ALine);
end;

function TSink.Ask(N: Int64): string;
begin
  Result := FTag + IntToStr(N);
end;

procedure TSink.Twice(const ALine: string; AEmit: TEmit);
begin
  AEmit(ALine);
  AEmit(ALine + '!');
  AEmit(IntToStr(Length(ALine)));
end;

procedure TSink.Pass(const ALine: string; AEmit: TEmit);
begin
  { the value goes on as it came }
  Self.Twice(ALine + '.', AEmit);
end;

function TSink.Asked(AAsk: TAsk; N: Int64): string;
begin
  Result := AAsk(N) + '/' + IntToStr(Length(AAsk(N + 1)));
end;

procedure TSink.Run();
var
  Other: TSink;
begin
  Self.Twice('ab', @Self.Emit);
  Self.Pass('cd', @Self.Emit);
  Self.Twice('x', @Self.Loud);
  Other := TSink.Create();
  Self.Twice('other', @Other.Emit);
  WriteLn(Other.FCount, ' ', Other.FTag, ' ', Self.Asked(@Other.Ask, 4));
  Other.Free();
end;

procedure Sinks();
var
  S: TSink;
begin
  S := TSink.Create();
  S.Run();
  WriteLn(S.FCount, ' ', S.FTag);
  S.Free();
  S := TLoudSink.Create();
  S.Run();
  WriteLn(S.FCount, ' ', S.FTag);
  S.Free();
end;

function ByLen(const A: string; const B: string): Int32;
begin
  Result := Length(A) - Length(B);
end;

function ByText(const A: string; const B: string): Int32;
begin
  Result := CompareStr(A, B);
end;

function Backwards(const A: string; const B: string): Int32;
begin
  Result := CompareStr(B, A);
end;

function MakeOne(): Pointer;
begin
  Result := Pointer(41);
end;

function MakeTwo(): Pointer;
begin
  Result := Pointer(42);
end;

function Stars(N: Int64): string;
var
  I: Int64;
begin
  Result := '';
  for I := 1 to N do
    Result := Result + '*';
end;

procedure Count(const S: string);
begin
  GTotal := GTotal + Length(S);
end;

function Pick(const A: string; const B: string; ACompare: TCompare): string;
begin
  if ACompare(A, B) < 0 then
    Result := A
  else
    Result := B;
end;

function PickEither(const A: string; const B: string; AText: Boolean): string;
var
  Cmp: TCompare;
begin
  if AText then
    Cmp := @ByText
  else
    Cmp := @ByLen;
  if Cmp = nil then
    Exit('?');
  Result := Pick(A, B, Cmp);
end;

function Thunk(ATable: Pointer; AIndex: Int64): Int64;
var
  Entry: ^Pointer;
  Make: TMake;
begin
  Entry := ATable + AIndex * 8;
  Make := TMake(Entry^);
  Exit(Int64(Make()));
end;

function Named(AName: TName; N: Int64): string;
begin
  { an owned result, used as an argument and as a value }
  Result := AName(N) + '|' + IntToStr(Length(AName(N + 1)));
end;

procedure Tell(ANote: TNote; const S: string);
begin
  ANote(S);
  ANote(S + S);
end;

procedure TellGlobal(const S: string);
begin
  GNote(S);
  GNote(IntToStr(Length(S)));
end;

procedure Sorted();
var
  L: TStringList;
  I: Int64;
begin
  L := TStringList.Create();
  L.Add('pear');
  L.Add('fig');
  L.Add('banana');
  L.Add('apple');
  L.CustomSort(@Backwards);
  for I := 0 to L.Count - 1 do
    Write(L[I], ' ');
  WriteLn();
  L.Sort();
  for I := 0 to L.Count - 1 do
    Write(L[I], ' ');
  WriteLn();
  L.Free();
end;

begin
  WriteLn(Pick('abc', 'de', @ByLen), ' ', Pick('abc', 'de', @ByText));
  WriteLn(PickEither('zz', 'aaa', True), ' ', PickEither('zz', 'aaa', False));
  GTable[0] := Pointer(@MakeOne);
  GTable[1] := Pointer(@MakeTwo);
  WriteLn(Thunk(@GTable[0], 0), ' ', Thunk(@GTable[0], 1));
  WriteLn(Named(@Stars, 3));
  GTotal := 0;
  Tell(@Count, 'abc');
  GNote := @Count;
  TellGlobal('hello');
  WriteLn(GTotal);
  Sorted();
  Sinks();
end.
