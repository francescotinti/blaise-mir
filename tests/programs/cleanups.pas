program cleanups;
type
  TFn = reference to procedure;
  IThing = interface
    procedure Hi();
  end;
  TInner = record
    Name: string;
    N: Int64;
    Items: array of string;
  end;
  TBase = class
    BName: string;
    BObj: TObject;
    destructor Destroy; override;
  end;
  TThing = class(TObject, IThing)
    procedure Hi();
    destructor Destroy; override;
  end;
  TKid = class(TBase)
    Title: string;
    Count: Int64;
    Other: TBase;
    List: array of Int64;
    Intf: IThing;
    Inner: TInner;
    Names: array[0..1] of string;
    Recs: array[0..1] of TInner;
    Fn: TFn;
    [Weak] Back: TBase;
    [Unretained] Raw: TBase;
  end;
  TPlain = class
    A, B: Int64;
  end;
destructor TBase.Destroy;
begin
  WriteLn('base gone ', BName);
end;
procedure TThing.Hi();
begin
  WriteLn('hi');
end;
destructor TThing.Destroy;
begin
  WriteLn('thing gone');
end;
procedure Run();
var
  K: TKid;
  B: TBase;
  P: TPlain;
  S: string;
begin
  S := 'x' + IntToStr(1);
  B := TBase.Create();
  B.BName := 'b' + S;
  K := TKid.Create();
  K.BName := 'k' + S;
  K.BObj := TObject.Create();
  K.Title := 't' + S;
  K.Other := TBase.Create();
  K.Other.BName := 'o' + S;
  SetLength(K.List, 3);
  K.Intf := TThing.Create();
  K.Inner.Name := 'i' + S;
  SetLength(K.Inner.Items, 2);
  K.Inner.Items[0] := 'ii' + S;
  K.Names[0] := 'n0' + S;
  K.Names[1] := 'n1' + S;
  K.Recs[1].Name := 'r1' + S;
  K.Fn := procedure begin WriteLn(S); end;
  K.Back := B;
  K.Raw := B;
  K.Intf.Hi();
  K.Fn();
  P := TPlain.Create();
  P.A := 3;
  WriteLn(P.A);
end;
begin
  Run();
  WriteLn('done');
end.
