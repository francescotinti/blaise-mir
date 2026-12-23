program storeorder;

{ A store to a counted place puts the new value in before it releases the
  old one: the destructor of the object that goes finds the new value, or
  nil, where it was. }

type
  IFoo = interface
    function Num(): Int;
  end;
  TA = class(TObject, IFoo)
    Id: Int;
    constructor Create(AId: Int);
    destructor Destroy; override;
    function Num(): Int;
  end;
  TRec = record
    A: TA;
    S: string;
  end;
  TF = reference to function: Int;
  THold = class
    F: TA;
    R: TRec;
    I: IFoo;
    K: TF;
    procedure SetF(X: TA);
    procedure SetI(X: TA);
    procedure SetK(X: TF);
    procedure SetR(X: Int);
    procedure Clear();
    procedure Drop();
  end;

  TOwner = class
    F: TA;
    R: TRec;
  end;

var
  Look: function: Int;
  Raw: Pointer;
  G: TA;
  H: THold;
  GS: array[0..1] of TA;
  GD: array of TA;
  GV: IFoo;
  PR: ^TRec;
  GR, GR2: TRec;
  GRA: array[0..1] of TRec;
  GDR: array of TRec;
  GK, K2: TF;

function IdOf(X: TA): Int;
begin
  if X = nil then
    Result := 0
  else
    Result := X.Id;
end;

constructor TA.Create(AId: Int);
begin
  Id := AId;
end;

destructor TA.Destroy;
begin
  if (Id = 1) and Assigned(Look) then
    WriteLn(' sees ', Look());
  inherited Destroy();
end;

function TA.Num(): Int;
begin
  Result := Id;
end;

procedure THold.SetF(X: TA);
begin
  F := X;
end;

procedure THold.SetI(X: TA);
begin
  I := X;
end;

procedure THold.SetK(X: TF);
begin
  K := X;
end;

function MkRec(N: Int): TRec;
begin
  Result.A := TA.Create(N);
  Result.S := 'r';
end;

procedure THold.SetR(X: Int);
begin
  R := MkRec(X);
end;

procedure THold.Clear();
begin
  F := nil;
end;

procedure THold.Drop();
begin
  F.Free();
end;

function Mk(N: Int): TF;
var
  A: TA;
begin
  A := TA.Create(N);
  Result := function: Int begin Result := A.Id end;
end;

function Call(const F: TF): Int;
begin
  if F = nil then
    Result := 0
  else
    Result := F();
end;

function NumOf(const V: IFoo): Int;
begin
  if V = nil then
    Result := 0
  else
    Result := V.Num();
end;

procedure Assign2(var X: TA);
begin
  X := TA.Create(2);
end;

procedure AssignNil(var X: TA);
begin
  X := nil;
end;

procedure FreeIt(var X: TA);
begin
  X.Free();
end;

procedure AssignRec(var X: TRec);
begin
  X := MkRec(2);
end;

procedure CopyRec(var X: TRec; const Y: TRec);
begin
  X := Y;
end;

function LRaw(): Int; begin Result := IdOf(TOwner(Raw).F) end;
function LRawR(): Int; begin Result := IdOf(TOwner(Raw).R.A) end;
function LG(): Int; begin Result := IdOf(G) end;
function LF(): Int; begin Result := IdOf(H.F) end;
function LS(): Int; begin Result := IdOf(GS[1]) end;
function LD(): Int; begin Result := IdOf(GD[1]) end;
function LV(): Int; begin Result := NumOf(GV) end;
function LHI(): Int; begin Result := NumOf(H.I) end;
function LR(): Int; begin Result := IdOf(GR.A) end;
function LHR(): Int; begin Result := IdOf(H.R.A) end;
function LRA(): Int; begin Result := IdOf(GRA[1].A) end;
function LDR(): Int; begin Result := IdOf(GDR[1].A) end;
function LK(): Int; begin Result := Call(GK) end;
function LHK(): Int; begin Result := Call(H.K) end;

procedure Objects();
var
  T: TA;
begin
  G := TA.Create(1); Look := @LG; Write('global'); G := TA.Create(2); Look := nil;
  G := TA.Create(1); Look := @LG; Write('global nil'); G := nil; Look := nil;
  G := TA.Create(1); Look := @LG; Write('global free'); G.Free(); Look := nil;
  T := TA.Create(2);
  G := TA.Create(1); Look := @LG; Write('global var'); G := T; Look := nil;
  H.F := TA.Create(1); Look := @LF; Write('field'); H.F := TA.Create(2); Look := nil;
  H.F := TA.Create(1); Look := @LF; Write('field var'); H.F := T; Look := nil;
  H.F := TA.Create(1); Look := @LF; Write('field nil'); H.F := nil; Look := nil;
  H.F := TA.Create(1); Look := @LF; Write('field free'); H.F.Free(); Look := nil;
  H.F := TA.Create(1); Look := @LF; Write('self field'); H.SetF(TA.Create(2)); Look := nil;
  H.F := TA.Create(1); Look := @LF; Write('self field nil'); H.Clear(); Look := nil;
  H.F := TA.Create(1); Look := @LF; Write('self field free'); H.Drop(); Look := nil;
  GS[1] := TA.Create(1); Look := @LS; Write('static element'); GS[1] := TA.Create(2); Look := nil;
  GS[1] := TA.Create(1); Look := @LS; Write('static element nil'); GS[1] := nil; Look := nil;
  GD[1] := TA.Create(1); Look := @LD; Write('dynamic element'); GD[1] := TA.Create(2); Look := nil;
  GD[1] := TA.Create(1); Look := @LD; Write('dynamic element var'); GD[1] := T; Look := nil;
  G := TA.Create(1); Look := @LG; Write('var param'); Assign2(G); Look := nil;
  G := TA.Create(1); Look := @LG; Write('var param nil'); AssignNil(G); Look := nil;
  G := TA.Create(1); Look := @LG; Write('var param free'); FreeIt(G); Look := nil;
  T := nil;
end;

{ an object that goes: each field is nil before what it held is released }
procedure Owners();
var
  O: TOwner;
begin
  O := TOwner.Create(); O.F := TA.Create(1); Raw := Pointer(O); Look := @LRaw; Write('owner goes'); O := nil; Look := nil;
  O := TOwner.Create(); O.R := MkRec(1); Raw := Pointer(O); Look := @LRawR; Write('owner goes, record'); O := nil; Look := nil;
end;

procedure Interfaces();
var
  V: IFoo;
  T: TA;
begin
  T := TA.Create(2);
  V := T;
  GV := TA.Create(1); Look := @LV; Write('interface global'); GV := TA.Create(2); Look := nil;
  GV := TA.Create(1); Look := @LV; Write('interface global var'); GV := V; Look := nil;
  GV := TA.Create(1); Look := @LV; Write('interface global object'); GV := T; Look := nil;
  GV := TA.Create(1); Look := @LV; Write('interface global nil'); GV := nil; Look := nil;
  H.I := TA.Create(1); Look := @LHI; Write('interface field'); H.I := TA.Create(2); Look := nil;
  H.I := TA.Create(1); Look := @LHI; Write('interface field var'); H.I := V; Look := nil;
  H.I := TA.Create(1); Look := @LHI; Write('interface field nil'); H.I := nil; Look := nil;
  H.I := TA.Create(1); Look := @LHI; Write('interface self field'); H.SetI(T); Look := nil;
  GV := nil;
  H.I := nil;
end;

procedure Records();
var
  T: TRec;
begin
  T := MkRec(2);
  GR.A := TA.Create(1); Look := @LR; Write('record field'); GR.A := TA.Create(2); Look := nil;
  GR := MkRec(1); Look := @LR; Write('record call'); GR := MkRec(2); Look := nil;
  GR := MkRec(1); Look := @LR; Write('record copy'); GR := T; Look := nil;
  GR := MkRec(1); Look := @LR; Write('record var param'); AssignRec(GR); Look := nil;
  GR := MkRec(1); Look := @LR; Write('record var param copy'); CopyRec(GR, T); Look := nil;
  PR := @GR; GR := MkRec(1); Look := @LR; Write('record pointer'); PR^ := T; Look := nil;
  GR := MkRec(1); Look := @LR; Write('record pointer call'); PR^ := MkRec(2); Look := nil;
  H.R := MkRec(1); Look := @LHR; Write('field record call'); H.R := MkRec(2); Look := nil;
  H.R := MkRec(1); Look := @LHR; Write('field record copy'); H.R := T; Look := nil;
  H.R := MkRec(1); Look := @LHR; Write('self field record call'); H.SetR(2); Look := nil;
  GRA[1] := MkRec(1); Look := @LRA; Write('element record call'); GRA[1] := MkRec(2); Look := nil;
  GRA[1] := MkRec(1); Look := @LRA; Write('element record copy'); GRA[1] := T; Look := nil;
  GDR[1] := MkRec(1); Look := @LDR; Write('dynamic element record call'); GDR[1] := MkRec(2); Look := nil;
  GDR[1] := MkRec(1); Look := @LDR; Write('dynamic element record copy'); GDR[1] := T; Look := nil;
end;

procedure Closures();
begin
  GK := Mk(1); Look := @LK; Write('closure global'); GK := Mk(2); Look := nil;
  GK := Mk(1); Look := @LK; Write('closure global nil'); GK := nil; Look := nil;
  K2 := Mk(2);
  GK := Mk(1); Look := @LK; Write('closure global var'); GK := K2; Look := nil;
  H.K := Mk(1); Look := @LHK; Write('closure field call'); H.K := Mk(2); Look := nil;
  H.K := Mk(1); Look := @LHK; Write('closure field var'); H.K := K2; Look := nil;
  H.K := Mk(1); Look := @LHK; Write('closure field nil'); H.K := nil; Look := nil;
  H.K := Mk(1); Look := @LHK; Write('closure self field'); H.SetK(Mk(2)); Look := nil;
  K2 := nil;
end;

begin
  H := THold.Create();
  SetLength(GD, 2);
  SetLength(GDR, 2);
  Objects();
  Owners();
  Interfaces();
  Records();
  Closures();
  WriteLn('end');
end.
