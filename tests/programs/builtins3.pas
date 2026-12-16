program builtins3;

{ The process handle of the runtime, the remaining file built-ins, strings
  compared for order, Assigned. }

uses
  SysUtils, Classes, process;

type
  TItem = class
    N: Int64;
  end;

function Order(const A, B: string): string;
begin
  Result := '';
  if A < B then
    Result := Result + '<';
  if A <= B then
    Result := Result + '{';
  if A > B then
    Result := Result + '>';
  if A >= B then
    Result := Result + '}';
end;

function OrderOfCalls(N: Int64): Boolean;
begin
  { both sides made for the comparison }
  Result := IntToStr(N) + 'a' < IntToStr(N) + 'b';
end;

function Has(P: Pointer; O: TItem): Int64;
begin
  Result := 0;
  if Assigned(P) then
    Result := Result + 1;
  if Assigned(O) then
    Result := Result + 2;
end;

function Echo(const AWhat: string): string;
var
  P: TProcess;
begin
  P := TProcess.Create(nil);
  P.Executable := '/bin/echo';
  P.Parameters.Add(AWhat);
  P.Parameters.Add('x' + AWhat);
  P.Execute();
  { the child is let finish first, so that all it wrote is read at once:
    read while it runs, the output comes in as many pieces as the timing
    gives, and the number of blocks allocated varies with it }
  P.WaitOnExit();
  Result := P.ReadOutput();
  Result := Trim(Result) + ' ' + IntToStr(P.ExitCode);
  if P.Running then
    Result := Result + ' running';
  P.Free();
end;

function Files(const ADir: string): string;
var
  A, B: string;
begin
  ForceDirectories(ADir + '/sub/deeper');
  A := ADir + '/sub/one.txt';
  B := ADir + '/sub/deeper/two.txt';
  WriteFile(A, 'payload');
  Result := '';
  if RenameFile(A, B) then
    Result := Result + 'moved ';
  if RenameFile(A, B) then
    Result := Result + 'again ';
  if FileExists(B) then
    Result := Result + 'there ';
  if not ForceDirectories(ADir + '/sub') then
    Result := Result + 'refused ';
  DeleteFile(B);
end;

var
  O: TItem;
begin
  WriteLn(Order('abc', 'abd'), ' ', Order('b', 'a'), ' ', Order('same', 'same'), ' ', Order('', 'a'));
  WriteLn(OrderOfCalls(4));
  O := TItem.Create();
  WriteLn(Has(nil, nil), Has(O, nil), Has(nil, O), Has(O, O));
  O.Free();
  WriteLn(Echo('hello'));
  WriteLn(Files(GetCurrentDir() + '/builtins3.tmp'));
  WriteLn(ParamCount());
end.
