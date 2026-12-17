# Living with upstream

## The arrangement

The Blaise repository is a git submodule in `upstream/`, pinned to one commit. blaise-mir adds units and its own driver, and uses upstream's units through their public interfaces. **No upstream file is ever edited**, so updating upstream cannot produce a merge conflict.

Used from upstream, as a library: the lexer, parser, semantic analysis, unit loader and unit interfaces, and the writer of the debugger's section (`uDebugOPDF`, fed with facts gathered here). Used as sources: the runtime and the standard library. Used only by the tests, as the oracle: the backend, the assembler and the linker.

## What ties this to upstream's internals

No file is edited, but the generated code has to work with upstream's runtime and behave as upstream's code does, so this project mirrors rules upstream does not promise to keep:

- when references are retained and released;
- the layout of type information, vtables, interface tables, published-method tables, strings and dynamic arrays, which the runtime reads;
- the layout of the unwind table and of the string-literal pool;
- symbol names (`typeinfo_…`, `vtable_…`, `__sN`, routine names), field offsets and vtable slots;
- the runtime's entry points and their calling conventions;
- the order in which upstream writes the routines of a module, which a debugger's answers depend on, and the `InCodegen` flag upstream's backend sets on the symbol table while it writes code;
- for byte-identical checks only: the assembler's encodings and the linker's layout.

A new upstream commit can change any of them. In the hybrid mode such a change arrives for free. In the independent mode it has to be redone by hand, and a mismatch shows up at run time, not at compile time. Likewise a new language construct is a compile error in `--mir-own` until the lowering covers it.

What keeps this under control:

- the pin is fixed and moved rarely, by decision;
- upstream's backend stays in the checks as the term of comparison: after a move, `tests/data.sh` shows a changed structure block by block, before anything runs, and the hybrid mode with `--mir-report` lists the constructs that are new.

## Moving the pin

```sh
git -C upstream fetch && git -C upstream checkout origin/master
./build.sh --rebuild-upstream
# the whole chain of docs/TESTING.md
git -C upstream rev-parse HEAD > upstream.pin
git add upstream upstream.pin
```

Move the pin only when the chain passes.

## Things met in upstream on the way

Nothing below has been reported or sent upstream. They were observed at upstream `4b1f5ce3` or `1d36ee84`; details are in the [design log](DESIGN-LOG.md) at the section given.

| What | Where | State |
|---|---|---|
| A `case` whose selector keeps a temporary alive takes the wrong branch: releasing the temporary overwrites the register holding the selector. | `tests/upstream-bugs/case-selector-temporary.pas`; log §11 | reproducible with the program given |
| A `Break`, `Continue`, `Exit` or `raise` that leaves a statement still holding a record returned by a call never releases it: one block leaked each time. | log §30 | measured with `heapcount.sh`; the IR reproduces the leak |
| The string produced by `UpCase` or `PChar` applied to a call's result is never released. | log §45–§46, §48 | measured; the IR reproduces the leak |
| The selector of a `case` over a string, when a call or a concatenation makes it (`case F() of`, `case A + B of`), is never released: one block leaked each time the statement runs. A selector that is a variable is not affected. | log §91 | measured; the IR reproduces the leak |
| A `raise` whose expression reads through the object a call returned (`raise E.Create(List[I].Name)`, `raise E.Create(Make().Name)`) never releases that object: it is kept for the end of a statement the raise never reaches, and the unwinder is told to release nothing from the raise on. | log §92 | measured; the IR reproduces the leak |
| The internal assembler copies and clears a `TParsedLine` record (three operands) for every line; about 30% of the compiler's self-compile time went to such copies in one sampling. | log §41 | a performance observation from one measurement, not a defect |
| Class references are compared at 32 bits (`cmpl`); with addresses above 4 GB two classes could compare equal. | log §50 | **not verified**; a reading of the generated code only |

Where upstream leaks, the IR leaks the same way on purpose: the heap-count checks require the two builds to agree, and a silent "fix" here would hide the difference instead of documenting it. The one exception is listed in [STATUS.md](STATUS.md).

## If any of this is offered upstream

Upstream's `CONTRIBUTING.adoc` asks for discussion before code, pull requests under 1,500 lines, and `Assisted-by:` rather than `Co-Authored-By:` for AI assistance. The commits in this repository carry `Co-Authored-By:` lines and would need rewording.
