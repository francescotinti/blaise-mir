program libtour;
{ Calls the routines of the standard library that neither the compiler nor
  upstream's suites ever run, so that their IR bodies run at least here. }

uses
  SysUtils, Classes, Contnrs, StrUtils, Streams;

procedure Strings();
var
  B: TStringBuilder;
begin
  WriteLn(ContainsText('Hello World', 'WORLD'), ' ', StartsText('he', 'Hello'), ' ',
    EndsStr('lo', 'Hello'), ' ', EndsText('LO', 'Hello'), ' ', EndsStr('x', 'Hello'));
  WriteLn(LeftStr('abcdef', 2), ' ', RightStr('abcdef', 2), ' ', MidStr('abcdef', 2, 3));
  WriteLn(Replace('a-b-c', '-', '+'), ' ', ReverseString('abc'), ' ',
    StuffString('abcdef', 1, 2, 'XY'));
  WriteLn('[', TrimLeft('  x '), '] [', PadLeft('7', 3), '] [', PadRight('7', 3, 46), ']');
  WriteLn(CountOccurrences('ab', 'ababab'), ' ', RemovePrefix('prefix-x', 'prefix-'), ' ',
    RemoveSuffix('x.pas', '.pas'), ' ', IsEmptyOrWhitespace('  '), ' ',
    IsEmptyOrWhitespace(' a '));
  WriteLn(CodePointCopy('abcdef', 1, 3), ' ', CodePointPos('cd', 'abcdef'));
  WriteLn(StrToInt64Def('12', 5), ' ', StrToInt64Def('x', 5), ' ', BoolToStr(True, True), ' ',
    BoolToStr(False, 'yes', 'no'), ' ', SameFileName('a/b', 'a/b'));
  B := TStringBuilder.Create();
  B.Append('one');
  B.AppendLine();
  B.Append('two');
  WriteLn(B.ToString());
  B.Free();
end;

procedure Lists();
var
  L: TStringList;
  O: TObjectList;
  S: string;
  X: TObject;
  N: Int64;
begin
  L := TStringList.Create();
  L.CommaText := 'a,b,c';
  for S in L do
    Write(S, ';');
  WriteLn(' ', L.Count);
  L.Free();
  O := TObjectList.Create(True);
  O.Add(TObject.Create());
  O.Add(TObject.Create());
  N := 0;
  for X in O do
    if X <> nil then
      N := N + 1;
  WriteLn(N);
  O.Free();
end;

procedure Components();
var
  Root, A, B: TComponent;
begin
  Root := TComponent.Create(nil);
  A := TComponent.Create(Root);
  B := TComponent.Create(Root);
  A.Name := 'first';
  B.Name := 'second';
  WriteLn(Root.ComponentCount, ' ', Root.Components[1].Name);
  A.Free();
  WriteLn(Root.ComponentCount, ' ', Root.Components[0].Name);
  Root.Free();
end;

procedure MemoryStreams();
var
  Src: TMemoryInputStream;
  Dst: TMemoryOutputStream;
  Reader: TStreamReader;
  Writer: TStreamWriter;
  Buf: TBuffer;
  Raw: array[0..15] of Byte;
  N: Int64;
begin
  Src := TMemoryInputStream.Create('line one' + #10 + 'line two' + #10);
  WriteLn(Src.Size(), ' ', Src.Position());
  Src.Seek(5, soBeginning);
  WriteLn(Src.Position());
  Src.Seek(0, soBeginning);
  Reader := TStreamReader.Create(Src, False);
  WriteLn(Reader.ReadLine(), '|', Reader.ReadLine(), '|', Reader.EndOfStream());
  Reader.Close();
  Reader.Free();
  Src.Close();
  Src.Free();

  Dst := TMemoryOutputStream.Create();
  Writer := TStreamWriter.Create(Dst, False);
  Writer.WriteString('abc');
  Writer.WriteLine('def');
  Writer.Flush();
  WriteLn(Dst.Size(), ' ', Dst.Position());
  Dst.Seek(0, soBeginning);
  Dst.Flush();
  Writer.Close();
  Writer.Free();
  Write(Dst.ToString());
  Dst.Free();

  Buf := TBuffer.Create();
  Raw[0] := 104;
  Raw[1] := 105;
  Raw[2] := 33;
  Buf.Write(@Raw[0], 3);
  WriteLn(Buf.Size(), ' ', Buf.IndexOf(33), ' ', Buf.IndexOf(90));
  N := Buf.Read(@Raw[8], 2);
  WriteLn(N, ' ', Raw[8], ' ', Raw[9], ' ', Buf.Size());
  Buf.Flush();
  Buf.Clear();
  WriteLn(Buf.Size());
  Buf.Close();
  Buf.Free();
end;

procedure BufferedStreams();
var
  Mem: TMemoryOutputStream;
  Out1: TBufferedOutputStream;
  Src: TMemoryInputStream;
  In1: TBufferedInputStream;
  Reader: TStreamReader;
  Writer: TStreamWriter;
  Raw: array[0..7] of Byte;
  N: Int64;
begin
  Mem := TMemoryOutputStream.Create();
  Out1 := TBufferedOutputStream.Create(Mem, 4);
  Writer := TStreamWriter.Create(Out1);
  Writer.WriteString('buffered text');
  Writer.Flush();
  Out1.Flush();
  WriteLn(Mem.ToString());
  Writer.Free();

  Src := TMemoryInputStream.Create('0123456789');
  In1 := TBufferedInputStream.Create(Src, 4);
  N := In1.Read(@Raw[0], 6);
  WriteLn(N, ' ', Raw[0], ' ', Raw[5]);
  Reader := TStreamReader.Create(In1);
  N := Reader.Read(@Raw[0], 2);
  WriteLn(N, ' ', Raw[0], ' ', Reader.ReadAll());
  Reader.Free();
end;

procedure Errors();
var
  A, B: Int64;
  O: TObject;
  L: TStringList;
begin
  A := 7;
  B := 0;
  try
    WriteLn(A div B);
  except
    on E: Exception do
      WriteLn('div: ', E.ClassName);
  end;
  try
    WriteLn(StrToInt('not a number'));
  except
    on E: Exception do
      WriteLn('convert: ', E.ClassName);
  end;
  try
    WriteLn(StrToInt64('9x'));
  except
    on E: Exception do
      WriteLn('convert64: ', E.ClassName);
  end;
  O := TObject.Create();
  try
    L := O as TStringList;
    WriteLn(L.Count);
  except
    on E: Exception do
      WriteLn('cast: ', E.ClassName);
  end;
  O.Free();
end;

begin
  Strings();
  Lists();
  Components();
  MemoryStreams();
  BufferedStreams();
  Errors();
end.
