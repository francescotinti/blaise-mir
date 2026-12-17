program threadfini;
uses SysUtils;
type
  IThing = interface
    function Id(): Int64;
  end;
  TW = class(TObject, IThing)
    N: Int64;
    function Id(): Int64;
    destructor Destroy(); override;
  end;
  TRec = record
    Name: string;
    Obj: TW;
    K: Int64;
  end;
  TFn = reference to function(X: Int64): Int64;
threadvar
  TS: string;
  TO1: TW;
  TA: array of string;
  TI: IThing;
  TR: TRec;
  TF: TFn;
  TFix: array[0..2] of string;
  TN: Int64;
var
  Keep: TW;
function TW.Id(): Int64;
begin
  Result := N;
end;
destructor TW.Destroy();
begin
  WriteLn('gone ', N);
end;
function Mk(N: Int64): TW;
begin
  Result := TW.Create();
  Result.N := N;
end;
procedure Setup(Base: Int64);
var
  L: Int64;
begin
  L := Base * 10;
  TS := 's' + IntToStr(Base);
  TO1 := Mk(Base + 1);
  SetLength(TA, 2);
  TA[0] := 'a' + IntToStr(Base);
  TA[1] := TS + 'b';
  TI := Mk(Base + 2);
  TR.Name := 'r' + IntToStr(Base);
  TR.Obj := Mk(Base + 3);
  TR.K := Base;
  TF := function(X: Int64): Int64
    begin
      Result := X + L;
    end;
  TFix[0] := 'f' + IntToStr(Base);
  TFix[2] := TS + TS;
  TN := Base;
end;
begin
  Setup(1);
  WriteLn(TS, ' ', TO1.N, ' ', TA[1], ' ', TI.Id(), ' ', TR.Name, ' ', TR.Obj.N, ' ', TF(5), ' ', TFix[2], ' ', TN);
  Setup(4);
  WriteLn(TS, ' ', TO1.N, ' ', TA[1], ' ', TI.Id(), ' ', TR.Name, ' ', TR.Obj.N, ' ', TF(5), ' ', TFix[2], ' ', TN);
  Keep := Mk(99);
  WriteLn('end');
end.
