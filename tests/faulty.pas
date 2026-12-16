program faulty;
{ Has an error the semantic pass reports: for the checks of how errors are told. }
var
  N: Int64;
begin
  N := 'seven';
  Undeclared(N);
end.
