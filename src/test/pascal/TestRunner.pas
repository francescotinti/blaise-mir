{
  blaise-mir - mid-level IR experiments on top of the Blaise compiler
  SPDX-License-Identifier: Apache-2.0 WITH Swift-exception
  Uses the Blaise compiler sources (Copyright (c) 2026 Graeme Geldenhuys and
  contributors) unmodified, as a library.
}
program TestRunner;

uses
  blaise.testing,
  blaise.testing.runner.text,
  Mir.Ir.Tests,
  Mir.Lower.Tests,
  Mir.Splice.Tests;

begin
  Halt(RunAll());
end.
