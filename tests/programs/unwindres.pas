program unwindres;

{ A function that raises after it has begun its result: what the result
  already holds is given up, whether the call was filling a variable, a
  field, or a closure's two words, and whether the exception is caught in
  the caller or further out. }

uses
  SysUtils;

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

  TFn = reference to function: Int64;

  THold = class
  public
    R: TRec;
    F: TFn;
    procedure Mine;
  end;

var
  Gone: Int64;

destructor TTrack.Destroy;
begin
  Inc(Gone);
  WriteLn('track ', Id, ' gone');
  inherited Destroy();
end;

function Half(AId: Int64): TRec;
begin
  Result.S := 's' + IntToStr(AId);
  Result.O := TTrack.Create();
  Result.O.Id := AId;
  raise Exception.Create('half ' + IntToStr(AId));
end;

function Whole(AId: Int64): TRec;
begin
  Result.S := 'w' + IntToStr(AId);
  Result.O := TTrack.Create();
  Result.O.Id := AId;
end;

function HalfClosure(AId: Int64): TFn;
var
  K: TTrack;
begin
  K := TTrack.Create();
  K.Id := AId;
  Result := function: Int64
    begin
      Result := K.Id;
    end;
  raise Exception.Create('closure ' + IntToStr(AId));
end;

procedure THold.Mine;
begin
  try
    R := Half(1);
  except
    on E: Exception do
      WriteLn('own field: ', E.Message);
  end;
end;

procedure Caught(H: THold);
var
  L: TRec;
  LF: TFn;
begin
  try
    H.R := Half(2);
  except
    on E: Exception do
      WriteLn('field: ', E.Message);
  end;
  try
    H.F := HalfClosure(3);
  except
    on E: Exception do
      WriteLn('closure field: ', E.Message);
  end;
  try
    L := Half(4);
  except
    on E: Exception do
      WriteLn('local: ', E.Message);
  end;
  try
    LF := HalfClosure(5);
  except
    on E: Exception do
      WriteLn('closure local: ', E.Message);
  end;
  { the place keeps what it had }
  L := Whole(6);
  try
    L := Half(7);
  except
    on E: Exception do
      WriteLn('kept ', L.S, ' ', L.O.Id, ': ', E.Message);
  end;
  try
    try
      H.R := Half(8);
    finally
      WriteLn('finally');
    end;
  except
    on E: Exception do
      WriteLn('through finally: ', E.Message);
  end;
  H.Mine();
end;

procedure Outer(H: THold);
var
  L: TRec;
begin
  { not caught here: this frame is unwound with the block still filled }
  L := Whole(9);
  H.R := Half(10);
  WriteLn('not reached ', L.S);
end;

var
  H: THold;
begin
  H := THold.Create();
  Caught(H);
  try
    Outer(H);
  except
    on E: Exception do
      WriteLn('outer: ', E.Message);
  end;
  H.Free();
  WriteLn('gone ', Gone);
end.
