program Formats;

{ Format through the IR: integer, Boolean and string arguments, owned and
  borrowed, nested calls and a raise while the block is half built. }

uses
  SysUtils;

type
  TItem = class
  public
    FName: string;
    FCount: Int;
    constructor Create(const AName: string; ACount: Int);
    function Describe: string;
    function Tag(ADepth: Int): string;
  end;

constructor TItem.Create(const AName: string; ACount: Int);
begin
  FName := AName;
  FCount := ACount;
end;

function TItem.Describe: string;
begin
  Result := Format('%s x%d', [FName, FCount]);
end;

function TItem.Tag(ADepth: Int): string;
begin
  if ADepth > 2 then
    raise Exception.Create(Format('too deep: %d', [ADepth]));
  Result := Format('<%s:%d>', [UpperCase(FName), ADepth]);
end;

function Plain: string;
begin
  Result := Format('nothing to fill', []);
end;

function Mixed(A: Int32; B: Int64; C: UInt8; const S: string): string;
begin
  Result := Format('%d %d %d [%s]', [A, B, C, S]);
end;

function Owned(N: Int; const S: string): string;
begin
  Result := Format('%s|%s|%d', [S + '!', IntToStr(N * 2), N - 100]);
end;

function BuiltFormat(N: Int): string;
var
  F: string;
begin
  F := '%d';
  Result := Format(F + ' of ' + F, [N, N + 1]);
end;

function Nested(AItem: TItem): string;
begin
  Result := Format('{%s} {%s}', [AItem.Describe(), Format('%d-%d', [AItem.FCount, 7])]);
end;

function Negative(N: Int32): string;
begin
  Result := Format('%d and %d', [N, -N]);
end;

function Guarded(AItem: TItem; ADepth: Int): string;
begin
  try
    Result := Format('%s then %s', [AItem.Describe(), AItem.Tag(ADepth)]);
  except
    on E: Exception do
      Result := Format('failed (%s)', [E.Message]);
  end;
end;

function Many(N: Int): Int;
var
  I: Int;
  S: string;
begin
  for I := 1 to N do
  begin
    S := Format('%d:%s', [I, S]);
    Result := Result + Length(S);
  end;
end;

var
  It: TItem;

begin
  It := TItem.Create('bolt', 12);
  WriteLn(Plain());
  WriteLn(Mixed(-5, 9000000000, 200, 'text'));
  WriteLn(Owned(21, 'own'));
  WriteLn(BuiltFormat(4));
  WriteLn(Nested(It));
  WriteLn(Negative(-2147483647));
  WriteLn(Guarded(It, 1));
  WriteLn(Guarded(It, 5));
  WriteLn(Many(40));
  It.Free();
end.
