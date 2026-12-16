program incelem;
uses SysUtils;
type
  TH = class
    Reads: array of Int64;
    Small: array of Int32;
    procedure Hit(R, N: Int64);
  end;
procedure TH.Hit(R, N: Int64);
var
  Depth: array of Int64;
begin
  SetLength(Depth, 4);
  Inc(Depth[R]);
  Inc(Depth[R], N);
  Dec(Depth[0]);
  Inc(Reads[R]);
  Inc(Small[R], N);
  WriteLn(Depth[R], ' ', Depth[0], ' ', Reads[R], ' ', Small[R]);
end;
var
  H: TH;
begin
  H := TH.Create();
  SetLength(H.Reads, 4);
  SetLength(H.Small, 4);
  H.Hit(1, 5);
  H.Hit(2, 70000000000);
  try
    H.Hit(9, 1);
  except
    on E: Exception do WriteLn('range');
  end;
  H.Free();
end.
