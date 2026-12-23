program unwindorder;

{ What a frame gives up when an exception unwinds it, and in which order:
  the temporaries of the statement that was running, of a word or a record,
  in the order they were taken, then the variables. }

uses SysUtils;
type
  TTrack = class
  public
    Id: Int64;
    destructor Destroy; override;
  end;
  TRec = record
    S: string;
    O: TTrack;
  end;
destructor TTrack.Destroy;
begin
  WriteLn('track ', Id, ' gone');
  inherited Destroy();
end;
function Mk(AId: Int64): TTrack;
begin
  Result := TTrack.Create();
  Result.Id := AId;
end;
function MkRec(AId: Int64): TRec;
begin
  Result.S := 'r';
  Result.O := Mk(AId);
end;
function Boom(): Int64;
begin
  raise Exception.Create('boom');
end;
procedure Use(A: TTrack; B: Int64);
begin
  WriteLn(A.Id, B);
end;
procedure UseRec(const A: TRec; B: Int64);
begin
  WriteLn(A.O.Id, B);
end;
procedure Use3(const A: TRec; B: TTrack; C: Int64);
begin
  WriteLn(A.O.Id, B.Id, C);
end;
procedure Use4(B: TTrack; const A: TRec; C: Int64);
begin
  WriteLn(A.O.Id, B.Id, C);
end;
procedure T;
var
  L: TTrack;
  X: TRec;
begin
  L := Mk(10);
  X := MkRec(13);
  Use3(MkRec(11), Mk(12), Boom());
end;
procedure U;
var
  L: TTrack;
begin
  L := Mk(20);
  Use4(Mk(22), MkRec(21), Boom());
end;
procedure P;
var
  L: TTrack;
begin
  L := Mk(1);
  Use(Mk(2), Boom());
end;
procedure Q;
var
  L: TTrack;
  M: TTrack;
begin
  L := Mk(3);
  M := Mk(4);
  UseRec(MkRec(5), Boom());
end;
procedure R;
var
  L: TTrack;
  S: string;
begin
  L := Mk(6);
  S := 'x' + IntToStr(L.Id);
  WriteLn(Mk(7).Id + Boom());
end;
begin
  try P(); except on E: Exception do WriteLn('p'); end;
  try Q(); except on E: Exception do WriteLn('q'); end;
  try T(); except on E: Exception do WriteLn('t'); end;
  try U(); except on E: Exception do WriteLn('u'); end;
  try R(); except on E: Exception do WriteLn('r'); end;
end.
