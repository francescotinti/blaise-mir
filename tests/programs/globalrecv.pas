program globalrecv;

{ An object kept in a module-level variable: its methods and properties,
  the object read after the arguments and kept for the call; a byte of a
  string that is a field; a for loop over a variable something else
  reaches through its address. }

uses
  SysUtils, Classes;

type
  TSec = class
    Data: string;
    Next: TSec;
  end;

  TRec = record
    Data: string;
    N: Int64;
  end;

  TBox = class
    Tag: string;
    function Show(const S: string): string;
    function Swap(): string;
  end;

function _StrToDouble(S: Pointer): Float64; external name '_StrToDouble';

var
  GL: TStringList;
  GB: TBox;
  GP: Pointer;

{ the string Trim makes is never released: upstream loses it, and so does
  the IR }
function Conv(const S: string): Float64;
begin
  Result := _StrToDouble(PChar(Trim(S)));
end;

procedure Mark();
begin
  GP := Pointer(@Conv);
end;

function TBox.Show(const S: string): string;
begin
  Result := Tag + '(' + S + ')';
end;

{ gives the variable another object while the first is still running }
function TBox.Swap(): string;
begin
  GB := TBox.Create();
  GB.Tag := 'new';
  Result := 'was ' + Tag;
end;

function Replace(): string;
begin
  GB := TBox.Create();
  GB.Tag := 'late';
  Result := 'arg';
end;

function Total(): Int64;
var
  J: Int64;
  S: string;
begin
  Result := 0;
  if GL <> nil then
    for J := 0 to GL.Count - 1 do
    begin
      S := IncludeTrailingPathDelimiter(GL.Strings[J]);
      Result := Result + Length(S) + GL.IndexOf(GL.Strings[J]);
    end;
end;

function Sum(S: TSec; I: Int64): Int64;
begin
  Result := (Ord(S.Data[I + 1]) and $FF) + Ord(S.Next.Data[I]);
end;

function SumR(const R: TRec; I: Int64): Int64;
begin
  Result := Ord(R.Data[I]) + R.N;
end;

procedure Probe(var N: Int64; out Seen: Boolean);
begin
  Seen := N = 2;
  if Seen then
    N := N + 1;
end;

function Steps(): Int64;
var
  Off: Int64;
  Hit: Boolean;
begin
  Result := 0;
  Off := 2;
  Probe(Off, Hit);
  if Hit then
    Result := 500 + Off;
  for Off := 0 to 5 do
    Result := Result * 10 + Off;
  Result := Result * 10 + Off;
  for Off := 3 downto 1 do
    Result := Result + Off;
  Probe(Off, Hit);
  if not Hit then
    Result := Result * 10 + Off;
end;

var
  A, C: TSec;
  R: TRec;
  I: Int64;
begin
  GL := TStringList.Create();
  for I := 1 to 30 do
    GL.Add('dir' + IntToStr(I));
  WriteLn(Total(), ' ', GL.Count, ' ', GL.Strings[3]);
  GL.Free();
  GL := nil;
  WriteLn(Total());

  GB := TBox.Create();
  GB.Tag := 'old';
  WriteLn(GB.Show(Replace()));
  WriteLn(GB.Swap(), ' ', GB.Tag);

  A := TSec.Create();
  C := TSec.Create();
  A.Data := 'abcdef';
  C.Data := 'uvwxyz';
  A.Next := C;
  R.Data := 'hello';
  R.N := 7;
  WriteLn(Sum(A, 2), ' ', SumR(R, 4), ' ', Steps());
  Mark();
  WriteLn(Conv('  2.5 ') + Conv(' 40 '), ' ', GP <> nil);
  try
    WriteLn(Sum(A, 5));
  except
    WriteLn('out of range');
  end;
  A.Next := nil;
  A.Free();
  C.Free();
end.
