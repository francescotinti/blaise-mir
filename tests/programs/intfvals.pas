program intfvals;
{ The interface a call returns, used where it stands: as an argument, as
  the value of an interface Result, and dropped by a statement.  The
  destructors say when each reference is given back. }
type
  ICur = interface
    function Shape(): Int;
  end;
  IPlat = interface
    function CreateCursor(AShape: Int): ICur;
  end;
  IWin = interface
    procedure SetCursor(ACur: ICur);
  end;
  TCur = class(TObject, ICur)
    FShape: Int;
    constructor Create(AShape: Int);
    destructor Destroy(); override;
    function Shape(): Int;
  end;
  TPlat = class(TObject, IPlat)
    function CreateCursor(AShape: Int): ICur;
    function Direct(AShape: Int): ICur;
  end;
  TWin = class(TObject, IWin)
    FCur: ICur;
    procedure SetCursor(ACur: ICur);
  end;
  TApp = class
    FPlat: IPlat;
    FWin: IWin;
    FObj: TPlat;
    procedure SetShape(AShape: Int);
    procedure SetDirect(AShape: Int);
    function Cursor(AShape: Int): ICur;
    function Cursor2(AShape: Int): ICur;
    procedure Discard(AShape: Int);
  end;
constructor TCur.Create(AShape: Int);
begin
  FShape := AShape;
end;
destructor TCur.Destroy();
begin
  WriteLn('cursor ', FShape, ' gone');
  inherited Destroy();
end;
function TCur.Shape(): Int;
begin
  Result := FShape;
end;
function TPlat.CreateCursor(AShape: Int): ICur;
begin
  Result := TCur.Create(AShape);
end;
function TPlat.Direct(AShape: Int): ICur;
begin
  Result := TCur.Create(AShape + 100);
end;
procedure TWin.SetCursor(ACur: ICur);
begin
  FCur := ACur;
  WriteLn('set ', ACur.Shape());
end;
function Free2(AShape: Int): ICur;
begin
  Result := TCur.Create(AShape + 200);
end;
procedure Take(ACur: ICur; N: Int);
begin
  WriteLn('take ', ACur.Shape(), ' ', N);
end;
procedure TApp.SetShape(AShape: Int);
begin
  FWin.SetCursor(FPlat.CreateCursor(AShape));
end;
procedure TApp.SetDirect(AShape: Int);
begin
  FWin.SetCursor(FObj.Direct(AShape));
  Take(Free2(AShape), 1);
  Take(FPlat.CreateCursor(AShape + 1), 2);
end;
function TApp.Cursor(AShape: Int): ICur;
begin
  Result := FPlat.CreateCursor(AShape);
end;
function TApp.Cursor2(AShape: Int): ICur;
begin
  Result := FObj.Direct(AShape);
end;
procedure TApp.Discard(AShape: Int);
begin
  FPlat.CreateCursor(AShape);
  FObj.Direct(AShape);
  WriteLn('discarded');
end;
var
  A: TApp;
  C: ICur;
begin
  A := TApp.Create();
  A.FObj := TPlat.Create();
  A.FPlat := A.FObj;
  A.FWin := TWin.Create();
  A.SetShape(1);
  A.SetShape(2);
  A.SetDirect(3);
  C := A.Cursor(5);
  WriteLn(C.Shape());
  C := A.Cursor2(6);
  WriteLn(C.Shape());
  A.Discard(7);
  C := nil;
  A.FWin := nil;
  A.FPlat := nil;
  A.FObj := nil;
  A.Free();
  WriteLn('end');
end.
