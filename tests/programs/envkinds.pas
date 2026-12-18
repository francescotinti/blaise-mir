program envkinds;

{ What a closure shares with its routine: a 'procedure of object' given as
  a parameter or kept in a local, a fixed array of integers. }

uses SysUtils;

type
  TProc = reference to procedure();
  TNotify = procedure(ASender: TObject) of object;
  TCount = function(): Int64;

  TButton = class
  public
    FName: string;
    FClicks: Int64;
    procedure Clicked(ASender: TObject);
    procedure Other(ASender: TObject);
  end;

  TSignal = class
  public
    FA, FB: TProc;
    procedure Connect(AProc: TProc);
    procedure ConnectMethod(AHandler: TNotify);
    procedure ConnectTwice(AFirst, ASecond: TNotify);
    procedure Emit();
  end;

procedure TButton.Clicked(ASender: TObject);
begin
  FClicks := FClicks + 1;
  WriteLn(FName, ' clicked ', FClicks);
end;

procedure TButton.Other(ASender: TObject);
begin
  WriteLn(FName, ' other');
end;

procedure TSignal.Connect(AProc: TProc);
begin
  if Assigned(FA) then
    FB := AProc
  else
    FA := AProc;
end;

procedure TSignal.ConnectMethod(AHandler: TNotify);
begin
  Connect(procedure()
    begin
      AHandler(Self);
    end);
end;

procedure TSignal.ConnectTwice(AFirst, ASecond: TNotify);
var
  Pick: TNotify;
  N: Int64;
begin
  N := 0;
  Pick := AFirst;
  Connect(procedure()
    begin
      N := N + 1;
      Pick(nil);
      if N = 1 then
        Pick := ASecond;
    end);
end;

procedure TSignal.Emit();
begin
  if Assigned(FA) then
    FA();
  if Assigned(FB) then
    FB();
end;

function Pairs(): Int64;
var
  Sv: array[0..1] of Int32;
  Sum: array[1..3] of Int64;
  P: TProc;
begin
  Sv[0] := 7;
  Sv[1] := 9;
  Sum[1] := 0;
  Sum[2] := 0;
  Sum[3] := 0;
  P := procedure()
    var
      I: Int64;
    begin
      for I := 1 to 3 do
        Sum[I] := Sum[I] + Sv[0] * I + Sv[1];
      Sv[0] := Sv[0] + 1;
    end;
  P();
  P();
  Result := Sum[1] + Sum[2] * 10 + Sum[3] * 100 + Sv[0] * 10000;
end;

procedure Run;
var
  B: TButton;
  S: TSignal;
begin
  B := TButton.Create();
  B.FName := 'ok';
  S := TSignal.Create();
  S.ConnectMethod(@B.Clicked);
  S.ConnectTwice(@B.Clicked, @B.Other);
  S.Emit();
  S.Emit();
  S.Emit();
  WriteLn(Pairs());
  S.FA := nil;
  S.FB := nil;
  S.Free();
  B.Free();
end;

begin
  Run();
end.
