program propstr;

{ An indexed property whose index is a string: the index written as a
  literal, read from a variable, and returned by a call (another read of
  the same property). }

type
  TNames = class
  public
    FCalls: Int64;
    function Quoted(const AName: string): string;
    property Q[AName: string]: string read Quoted;
  end;

function TNames.Quoted(const AName: string): string;
begin
  Inc(FCalls);
  Result := '<' + AName + '>';
end;

procedure Run;
var
  N: TNames;
  S: string;
begin
  N := TNames.Create();
  S := 'v';
  WriteLn(N.Q['a']);
  WriteLn(N.Q[S]);
  WriteLn(N.Q[N.Q['b']]);
  S := N.Q[N.Q[S]];
  WriteLn(S, ' ', N.FCalls);
  N.Free();
end;

begin
  Run();
end.
