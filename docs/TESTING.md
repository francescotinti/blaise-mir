# Testing

Upstream is the oracle. A check passes when blaise-mir's result is the same as upstream's: the same output, the same heap behaviour, or the same bytes. The one declared exception is memory upstream leaks and blaise-mir frees: `tests/heap-differences.txt` names each program and the number of blocks, and the checks require exactly that.

Why heap counts: output alone does not show a reference that is never released, or one released twice that happens not to crash. `tests/heapcount.sh` counts, under gdb, how many times a program enters the runtime's allocation and release routines.

## The chain

Run after every change, in this order. About 40 minutes in all.

| Command | What it proves |
|---|---|
| `./build.sh` | builds `target/blaise-mir` with the pinned upstream compiler |
| `./tests/unit.sh` | unit tests of the IR, the lowering and the splicer |
| `./tests/encode.sh` | **assembler**: the object written here is byte-identical to the one upstream's assembler writes, for every test program, the compiler, the standard library's tests and each runtime unit; unknown texts are refused |
| `./tests/link.sh` | **linker**: the executable written here is byte-identical to the one upstream's linker writes from the same objects — static and dynamic — for every test program, the compiler, the standard library's tests and hand-written objects; the programs run as upstream's builds do; the runtime objects define what upstream's define |
| `./tests/debug.sh` | **debugger**: every test program built on its own with `--debug-opdf` has upstream's routine order and upstream's debug records but for the cases listed in [DEBUGGER.md](DEBUGGER.md); with `PDR` set, `pdr` prints the same on the two builds |
| `./tests/leak.sh` | **leak report**: every test program built with `--debug` on its own, in hybrid mode and by upstream prints the same lines (sorted: the report's order follows addresses) and ends the same, but where blaise-mir frees what upstream leaks: there its report may only lack lines; the compiler built with `--debug` reports no leak upstream's build does not report |
| `./tests/selfhost.sh` | **self-hosting**: blaise-mir built by itself builds itself again to the same bytes; with no upstream binary reachable it builds the runtime, every test program and upstream's compiler, which rebuilds itself identically |
| `./tests/check.sh --self` | **hybrid mode**: every test program built through the IR prints, allocates and frees as upstream's build does (plus the declared frees); the upstream compiler built through blaise-mir rebuilds itself byte-identically; frame sizes stay within bounds |
| `./tests/own.sh` | **independent mode**: the same, with the module written without upstream's code generator |
| `./tests/data.sh` | **data**: every block of class and interface data is the one upstream's backend writes; the walk meets exactly the routines upstream's text has, bound the same way |
| `./tests/suite.sh` | upstream's own test suites (standard library and compiler), built by upstream and through the IR, report the same, test by test |
| `./tests/suite.sh --own` | the same, built without upstream's code generator |
| `./tests/workloads.sh` | the compiler built with IR routines, run in ways the self-rebuild never does (other targets, incremental builds, dumps, faulty sources), writes the same files, streams and exit codes as upstream's |

The suites reach code the self-rebuild never runs: the arm64 backend, the Mach-O and PE writers, error paths. One compiler test fails for want of its environment; what is required is that it fails the same way in both builds.

With the optimiser the chain is run twice: as it is, and with `BLAISE_MIR_OPT=1` in the environment, which makes every build of every script an optimised one (the debugger check excepted: a build for a debugger is never optimised). Both runs have to end the same way. `tools/measure.sh` gives the sizes and times.

## Helpers

| Script | Use |
|---|---|
| `tests/heapcount.sh PROGRAM` | prints `small-alloc large-alloc small-free large-free` |
| `tests/heapsame.sh PROGRAM "UPSTREAM-COUNTS" "OUR-COUNTS"` | true when the counts agree, given what `tests/heap-differences.txt` declares for the program |
| `tests/weakallocs.sh PROGRAM` | prints how many blocks the runtime's table of weak references took in a run; `check.sh` counts them apart when it compares the compiler's two builds, since their number follows the addresses of the objects (design log, section 117) |
| `tests/frames.sh UPSTREAM_BIN IR_BIN [LIMIT]` | compares the frame of every routine in two builds; a much larger frame in a recursive routine lowers the recursion depth the stack bears |
| `tests/ircoverage.sh SYMBOLS PROGRAM` | which of the routines the IR wrote a run really executes (gdb with Python) |
| `./tests/suite.sh --coverage`, `./tests/workloads.sh --coverage` | the same, over the suites and the workloads |

## Debugger check

`tests/debug.sh` needs `python3`. Its sessions need `pdr` (from [opdebugger](https://github.com/graemeg/opdebugger), built unmodified) named by `$PDR`; without it the records and the routine order are still compared. With `$PDR` set, `check.sh` also steps through a program built in hybrid mode with `--debug-opdf`.

## Finding the routine behind a difference

In hybrid mode, `--mir-range FROM UPTO` sends only some routines through the IR. Halve the range until one routine is left, then compare its IR (`--emit-mir --mir-only NAME`) and its assembly with upstream's.

## Test sources

- `tests/programs/`: 196 programs, each written for one family of constructs; every check that says "every test program" runs all of them.
- `tests/units/`: three programs made of units of their own (units that use each other, a property written from a unit that does not see its setter, arrays of one name in two units), built both ways by `tests/own.sh`.
- `tests/broken.pas`, `tests/faulty.pas`: sources with errors, for the checks of how errors are reported.
- `tests/upstream-bugs/`: see [UPSTREAM.md](UPSTREAM.md).
