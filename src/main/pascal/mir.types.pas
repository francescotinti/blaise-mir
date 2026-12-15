{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
unit mir.types;

{ Value types of the IR.  Signedness is not part of the type: the
  instructions that care (division, comparison, widening) say which one they
  mean.  A value of a float type is carried, when constant, as its bit
  pattern.  Aggregates have no value type: they live in memory (a slot, a
  global, the heap) and are reached through a ptr. }

interface

type
  TMirType = (mtVoid, mtI8, mtI16, mtI32, mtI64, mtF32, mtF64, mtPtr);

function MirTypeName(AType: TMirType): string;
function ParseMirType(const AName: string; out AType: TMirType): Boolean;
{ Size in bytes; 0 for void.  ptr is 8: both supported CPUs are 64-bit. }
function MirTypeSize(AType: TMirType): Int;
function MirIsInt(AType: TMirType): Boolean;
function MirIsFloat(AType: TMirType): Boolean;

implementation

function MirTypeName(AType: TMirType): string;
begin
  case AType of
    mtVoid: Result := 'void';
    mtI8:   Result := 'i8';
    mtI16:  Result := 'i16';
    mtI32:  Result := 'i32';
    mtI64:  Result := 'i64';
    mtF32:  Result := 'f32';
    mtF64:  Result := 'f64';
  else
    Result := 'ptr';
  end;
end;

function ParseMirType(const AName: string; out AType: TMirType): Boolean;
var
  T: TMirType;
begin
  Result := False;
  for T := mtVoid to mtPtr do
    if MirTypeName(T) = AName then
    begin
      AType := T;
      Exit(True);
    end;
end;

function MirTypeSize(AType: TMirType): Int;
begin
  case AType of
    mtVoid: Result := 0;
    mtI8:   Result := 1;
    mtI16:  Result := 2;
    mtI32:  Result := 4;
    mtF32:  Result := 4;
  else
    Result := 8;
  end;
end;

function MirIsInt(AType: TMirType): Boolean;
begin
  Result := (AType = mtI8) or (AType = mtI16) or (AType = mtI32) or (AType = mtI64);
end;

function MirIsFloat(AType: TMirType): Boolean;
begin
  Result := (AType = mtF32) or (AType = mtF64);
end;

end.
