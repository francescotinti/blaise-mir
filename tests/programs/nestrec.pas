program nestrec;
uses SysUtils;
type
  TItem = record
    Text: string;
    Key: string;
    N: Int;
  end;
  TWin = class
    FPrefix: string;
    FCount: Int;
    function Show(const AName: string): string;
  end;
function TWin.Show(const AName: string): string;
var
  Total: Int;
  Last: TItem;
  function ItemFor(const AText, AIndent: string): TItem;
  begin
    Result.Text := AIndent + AText;
    Result.Key := Self.FPrefix + ':' + AText;
    Result.N := Self.FCount + Total;
    Total := Total + 1;
  end;
  procedure AddSub(const AText: string; ADepth: Int);
  var
    It: TItem;
  begin
    if ADepth > 2 then
      Exit;
    It := ItemFor(AText, '  ');
    WriteLn(It.Text, ' ', It.Key, ' ', It.N);
    AddSub(AText + '.', ADepth + 1);
  end;
begin
  Total := 0;
  Last := ItemFor(AName, '');
  WriteLn(Last.Text, ' ', Last.Key, ' ', Last.N);
  AddSub(AName, 0);
  WriteLn(ItemFor('z', '-').Key);
  Result := Last.Key + '/' + IntToStr(Total);
end;
type
  INamed = interface
    function Name(): string;
  end;
  TNamed = class(TObject, INamed)
    FName: string;
    function Name(): string;
  end;
function TNamed.Name(): string;
begin
  Result := FName;
end;
function Intf(const P: string): string;
var
  Count: Int;
  function Make(const S: string): INamed;
  var
    O: TNamed;
  begin
    O := TNamed.Create();
    O.FName := P + S + IntToStr(Count);
    Count := Count + 1;
    Result := O;
  end;
var
  A, B: INamed;
begin
  Count := 0;
  A := Make('a');
  B := Make('b');
  Result := A.Name() + B.Name();
end;
function Outer(N: Int): string;
var
  Base: string;
  function Make(K: Int): TItem;
  begin
    Result.Text := Base + IntToStr(K);
    Result.Key := 'k';
    Result.N := K * N;
  end;
begin
  Base := 'b';
  Result := Make(3).Text + IntToStr(Make(4).N);
end;
var
  W: TWin;
begin
  W := TWin.Create();
  W.FPrefix := 'p';
  W.FCount := 10;
  WriteLn(W.Show('name'));
  WriteLn(Outer(5));
  WriteLn(Intf('i'));
end.
