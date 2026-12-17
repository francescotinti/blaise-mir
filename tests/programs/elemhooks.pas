program elemhooks;
uses SysUtils;
type
  TW = class
    N: Int64;
    destructor Destroy(); override;
  end;
  TIn = record
    Tag: string;
    Vals: array of Int64;
  end;
  TRec = record
    Name: string;
    Obj: TW;
    K: Int64;
    Inner: TIn;
    Pair: array[0..1] of string;
  end;
  TPair = array[0..1] of string;
var
  A, B: array of TRec;
  P: array of TPair;
  I: Int64;
destructor TW.Destroy();
begin
  WriteLn('gone ', N);
end;
procedure Fill(var X: array of TRec; Base: Int64);
var
  J: Int64;
begin
  for J := 0 to High(X) do
  begin
    X[J].Name := 'n' + IntToStr(Base + J);
    X[J].Obj := TW.Create();
    X[J].Obj.N := Base + J;
    X[J].K := J;
    X[J].Inner.Tag := 't' + IntToStr(J);
    SetLength(X[J].Inner.Vals, 2);
    X[J].Pair[1] := X[J].Name + '!';
  end;
end;
procedure Work();
var
  L, M: array of TRec;
  Q: array of TPair;
begin
  SetLength(L, 3);
  Fill(L, 10);
  SetLength(M, 2);
  Fill(M, 20);
  SetLength(M, 5);
  M[2].Obj := L[2].Obj;
  M[4].Name := 'last';
  SetLength(L, 1);
  WriteLn(Length(L), ' ', Length(M), ' ', M[1].Name, ' ', M[2].Obj.N, ' ', M[4].Name, ' ', M[1].Pair[1]);
  SetLength(Q, 2);
  SetLength(Q, 4);
  WriteLn(Length(Q));
  SetLength(M, 0);
  WriteLn('work done');
end;
begin
  Work();
  SetLength(A, 2);
  Fill(A, 100);
  SetLength(B, 1);
  Fill(B, 200);
  SetLength(B, 3);
  B[2].Name := A[1].Name;
  B[2].Obj := A[1].Obj;
  SetLength(A, 1);
  SetLength(P, 2);
  SetLength(P, 1);
  for I := 0 to High(B) do
    WriteLn(B[I].Name, ' ', B[I].K);
  WriteLn(Length(P));
end.
