program intfstack;
{ Interface parameters that do not all find a register: the two words are
  two arguments one after the other, the rest on the stack; in a
  constructor, a routine and a method called through an interface. }
type
  IA = interface
    function Name(): string;
  end;
  IMix = interface
    function Mix(A, B, C, D: Int; AX: IA; AY: IA): string;
  end;
  TA = class(TObject, IA)
    FName: string;
    constructor Create(const AName: string);
    function Name(): string;
  end;
  TMix = class(TObject, IMix)
    function Mix(A, B, C, D: Int; AX: IA; AY: IA): string;
  end;
  TJob = class
    FFirst, FSecond, FThird: IA;
    FPath: string;
    FN: Int;
    constructor Create(AFirst: IA; AN, AM: Int; const APath: string; ASecond: IA; AThird: IA; AZ: Int);
    procedure Show();
  end;
constructor TA.Create(const AName: string);
begin
  FName := AName;
end;
function TA.Name(): string;
begin
  Result := FName;
end;
constructor TJob.Create(AFirst: IA; AN, AM: Int; const APath: string; ASecond: IA; AThird: IA; AZ: Int);
begin
  FFirst := AFirst;
  FSecond := ASecond;
  FThird := AThird;
  FPath := APath;
  FN := AN + AM + AZ;
end;
procedure TJob.Show();
begin
  WriteLn(FFirst.Name(), ' ', FSecond.Name(), ' ', FThird.Name(), ' ', FPath, ' ', FN);
end;
function TMix.Mix(A, B, C, D: Int; AX: IA; AY: IA): string;
begin
  Result := AX.Name() + '-' + AY.Name();
  WriteLn(A * 1000 + B * 100 + C * 10 + D, ' ', Result);
end;
function Six(A, B, C, D, E: Int; AI: IA; AJ: IA): string;
begin
  Result := AI.Name() + AJ.Name();
  WriteLn(A + B + C + D + E, ' ', Result);
end;
var
  X, Y, Z: IA;
  J: TJob;
  M: IMix;
begin
  X := TA.Create('x');
  Y := TA.Create('y');
  Z := TA.Create('z');
  J := TJob.Create(X, 1, 2, 'path', Y, Z, 4);
  J.Show();
  WriteLn(Six(1, 2, 3, 4, 5, Z, X));
  M := TMix.Create();
  WriteLn(M.Mix(1, 2, 3, 4, Y, Z));
  M := nil;
  J.Free();
end.
