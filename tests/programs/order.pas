program Order;

{ The order in which a call evaluates its receiver and its arguments, and
  indexed properties. }

uses
  Classes, Contnrs;

type
  TT = class
  public
    FN: Int;
    FItems: TObjectList;
    FNames: TStringList;
    function Plus(A, B: TT): Int;
    function Pick(I: Int): TT;
    function NameLen(I: Int): Int;
    function Same(I: Int; const S: string): Boolean;
    procedure Store(I: Int; const S: string);
    procedure Swap(I, J: Int);
    property At[I: Int]: TT read Pick;
  end;

function Say(N: Int): TT;
begin
  WriteLn('  say ', N);
  Result := TT.Create();
  Result.FN := N;
end;

function Idx(N: Int): Int;
begin
  WriteLn('  idx ', N);
  Result := N;
end;

function TT.Plus(A, B: TT): Int;
begin
  Result := FN * 100 + A.FN * 10 + B.FN;
end;

function TT.Pick(I: Int): TT;
begin
  Result := TT(FItems.Items[I]);
end;

function TT.NameLen(I: Int): Int;
begin
  Result := Length(FNames.Strings[I]) + FNames.Count;
end;

function TT.Same(I: Int; const S: string): Boolean;
begin
  Result := FNames.Strings[I] = S;
end;

procedure TT.Store(I: Int; const S: string);
begin
  FNames.Strings[I] := S;
  FNames[I + 1] := FNames[I];
end;

procedure TT.Swap(I, J: Int);
var
  O: TObject;
begin
  O := FItems.Items[I];
  FItems.Items[I] := FItems.Items[J];
  FItems.Items[J] := O;
end;

{ Through the IR. }

function ReceiverAndArguments: Int;
begin
  Result := Say(1).Plus(Say(2), Say(3));
end;

function IndexThenReceiver(T: TT): Int;
begin
  Result := T.At[Idx(1)].FN + T.Pick(Idx(0)).FN + T.FItems.Count;
end;

function Chained(T: TT): Int;
begin
  Result := T.At[Idx(0)].Plus(T.At[Idx(1)], Say(4));
end;

function Second(L: TObjectList): TObject;
begin
  Result := L[1];
end;

var
  T, A, B: TT;

begin
  T := TT.Create();
  T.FItems := TObjectList.Create(False);
  T.FNames := TStringList.Create();
  A := Say(7);
  B := Say(8);
  T.FItems.Add(A);
  T.FItems.Add(B);
  T.FNames.Add('one');
  T.FNames.Add('three');
  T.FNames.Add('x');
  WriteLn(ReceiverAndArguments());
  WriteLn(IndexThenReceiver(T));
  WriteLn(Chained(T));
  WriteLn(T.NameLen(0), ' ', T.NameLen(1), ' ', T.Same(1, 'three'), ' ', T.Same(0, 'three'));
  T.Store(0, 'changed');
  WriteLn(T.FNames[0], ' ', T.FNames[1], ' ', T.FNames[2]);
  T.Swap(0, 1);
  WriteLn(T.At[0].FN, ' ', TT(Second(T.FItems)).FN);
end.
