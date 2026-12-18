program recclos;
{ A record with a closure among its fields: copied, kept in a dictionary,
  returned, and the closure called and compared where the record is. }
uses
  SysUtils, Generics.Collections;
type
  TReply = reference to procedure(const S: string);
  TPending = record
    Command: string;
    Watch: Int;
    Reply: TReply;
  end;
  TSession = class
    FPending: TDictionary<Int, TPending>;
    FSeq: Int;
    FLast: TPending;
    constructor Create();
    destructor Destroy(); override;
    procedure Send(const ACommand: string; AReply: TReply);
    procedure Answer(ASeq: Int; const AText: string);
  end;
constructor TSession.Create();
begin
  FPending := TDictionary<Int, TPending>.Create();
end;
destructor TSession.Destroy();
begin
  FPending.Free();
  inherited Destroy();
end;
procedure TSession.Send(const ACommand: string; AReply: TReply);
var
  P: TPending;
begin
  FSeq := FSeq + 1;
  P.Command := ACommand;
  P.Watch := -1;
  P.Reply := AReply;
  FPending.Add(FSeq, P);
  FLast := P;
end;
procedure TSession.Answer(ASeq: Int; const AText: string);
var
  P, Q: TPending;
begin
  if not FPending.TryGetValue(ASeq, P) then
  begin
    WriteLn('no request ', ASeq);
    Exit;
  end;
  FPending.Remove(ASeq);
  Q := P;
  if Q.Reply <> nil then
    Q.Reply(P.Command + ': ' + AText)
  else
    WriteLn(P.Command, ' has no reply');
end;
function Make(const ACommand: string; N: Int): TPending;
begin
  Result.Command := ACommand;
  Result.Watch := N;
  Result.Reply := procedure(const S: string) begin WriteLn(N, ' made: ', S); end;
end;
var
  S: TSession;
  Count: Int;
  M: TPending;
begin
  S := TSession.Create();
  Count := 0;
  S.Send('threads', procedure(const T: string) begin Count := Count + 1; WriteLn(Count, ' ', T); end);
  S.Send('stack', nil);
  S.Send('scopes', procedure(const T: string) begin Count := Count + 10; WriteLn(Count, ' ', T); end);
  S.Answer(2, 'two');
  S.Answer(1, 'one');
  S.Answer(1, 'again');
  M := Make('made', 5);
  M.Reply('direct');
  S.FLast := M;
  S.FLast.Reply('through the field');
  M.Reply := nil;
  S.Free();
  WriteLn('end ', Count);
end.
