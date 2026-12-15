program Output;

{ Write and WriteLn through the IR, one runtime call per argument chosen by
  its type; static members of a class; ClassName. }

type
  TColor = (cRed, cGreen, cBlue);

  TShape = class
  public
    FSides: Int;
    static var Made: Int;
    static var LastName: string;
    static function Make(ASides: Int): TShape;
    static procedure Reset;
    function Describe: string; virtual;
  end;

  TSquare = class(TShape)
  public
    function Describe: string; override;
  end;

static function TShape.Make(ASides: Int): TShape;
begin
  if ASides = 4 then
    Result := TSquare.Create()
  else
    Result := TShape.Create();
  Result.FSides := ASides;
end;

static procedure TShape.Reset;
begin
end;

function TShape.Describe: string;
begin
  Result := 'shape';
end;

function TSquare.Describe: string;
begin
  Result := 'square';
end;

function Twice(const S: string): string;
begin
  Result := S + S;
end;

procedure Numbers(A: Int8; B: UInt8; C: Int16; D: UInt16; E: Int32; F: UInt32; G: Int64;
  H: UInt64);
begin
  WriteLn(A, ' ', B, ' ', C, ' ', D);
  WriteLn(E, ' ', F, ' ', G, ' ', H);
  Write(A + B, '|');
  Write(G * 2);
  WriteLn();
  WriteLn(F + 1, ' ', D + 1, ' ', H - 1);
end;

procedure Texts(const S: string; Ok: Boolean; C: TColor);
begin
  WriteLn(S, Ok, not Ok, ' ', Ord(C));
  WriteLn(Twice(S), '-', S + '!', '-', Twice(S + '?'));
  Write('');
  WriteLn(StdErr, 'to stderr ', S, 5);
  WriteLn();
  Write(S);
  Write(Ok);
  WriteLn(Length(S) > 2);
end;

procedure Statics(N: Int);
var
  S: TShape;
begin
  S := TShape.Make(N);
  TShape.Made := TShape.Made + 1;
  TShape.LastName := S.ClassName + ':' + S.Describe();
  TShape.Reset();
  WriteLn(TShape.Made, ' ', TShape.LastName, ' ', S.ClassName, ' ', TShape.Make(4).ClassName);
  S.Free();
end;

begin
  Numbers(-128, 255, -32768, 65535, -2147483648, 4294967295, -9223372036854775807,
    18446744073709551615);
  Numbers(1, 2, 3, 4, 5, 6, 7, 8);
  Texts('abc', True, cBlue);
  Texts('', False, cRed);
  Statics(3);
  Statics(4);
end.
