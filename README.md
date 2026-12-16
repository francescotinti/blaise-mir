# blaise-mir

Experiments towards a mid-level IR for the [Blaise](https://github.com/graemeg/blaise) Object Pascal compiler, built on top of the compiler's own sources without modifying them.

The upstream repository is a git submodule in `upstream/`, pinned to the commit in `upstream.pin`. This project adds units and its own driver; it never edits an upstream file, so updating upstream cannot produce merge conflicts.

## Build and check

```sh
git submodule update --init
BOOTSTRAP=/path/to/a/blaise/binary ./build.sh   # BOOTSTRAP only for the first build
./tests/check.sh                                # add --self to rebuild the upstream compiler through blaise-mir
```

`build.sh` builds the upstream compiler at the pinned commit, then uses it to build `target/blaise-mir`.

## What exists

- `BlaiseMir.pas`: a driver that runs upstream's loader, semantic analysis, native backend, assembler and linker through their public units (whole-program path).
- `mir.splice`: finds every routine in the assembly upstream generates and replaces the body of the ones the IR covers.
- `mir.types`, `mir.instr`, `mir.build`, `mir.print`, `mir.parse`, `mir.verify`: the IR, its builder, its textual form (the format is described at the top of `mir.instr.pas`) and its verifier.
- `mir.unwind`: reads and rewrites upstream's exception-unwind table, so that a frame compiled through the IR releases what it owns when an exception passes through it.
- `mir.lower` and its layers `mir.lower.base`, `.calls`, `.expr`, `.stmt`: upstream AST to IR, for the constructs listed at the top of `mir.lower.pas`: integers of every width, class references and strings with reference counting, methods, fields, static and virtual calls, constructor calls, `Free`, `raise`, `try`/`finally` and `try`/`except`, string literals, concatenation, `Format` and the runtime's string routines, `S[I]`, `in` over a set literal, plain records, module-level variables, arrays in fields, dynamic arrays as locals, parameters and results, `SetLength` of a local string, `P[I]` on a `PChar`, tables of constants, pointers, `Write`/`WriteLn`, static members, arguments by reference (locals and fields), `is` and casts, `@`, calls to external routines and to nested ones, the built-in memory and file routines, functions returning a record, records with reference-counted fields as locals, parameters, results and whole copies, routine addresses and method pointers as parameters and the calls through them, strings and objects reached through typed pointers, weak fields, thread variables of plain values, and 64-bit floats. A routine using anything else keeps its upstream body.
- `mir.emit.x86_64`: IR to x86-64 assembly, without register allocation.

```sh
target/blaise-mir --source prog.pas --output prog                 # upstream code only
target/blaise-mir --source prog.pas --output prog --mir           # covered routines go through the IR
target/blaise-mir --source prog.pas --mir-report                  # which routines, and why not the others
target/blaise-mir --source prog.pas --emit-mir --mir-only Fib     # print one routine's IR
target/blaise-mir --source prog.pas --list-routines
```

`./tests/unit.sh` runs the unit tests; `./tests/check.sh` compares whole programs against the upstream compiler: their output, and (with gdb installed) how many blocks they allocate and free, since output alone does not show a reference that is never released. `--debug-opdf` emits upstream's OPDF debug information, with the IR's own line records for the routines it wrote (variables of those routines are not described yet); `pdr` from https://github.com/graemeg/opdebugger reads it, and `check.sh` uses the one at `$PDR` or `~/IdeaProjects/opdebugger/pdr-cli/target/pdr` when present. `--mir-range FROM UPTO` sends only some routines through the IR, to find by bisection the one behind a difference.

Not handled yet: a unit as the top source, prebuilt unit objects on the search path, implementation-use cycles between units, targets other than the host, and every language construct outside the list in `mir.lower.pas`.

## Moving the pin

```sh
git -C upstream fetch && git -C upstream checkout origin/master
./build.sh --rebuild-upstream && ./tests/unit.sh && ./tests/check.sh --self
git -C upstream rev-parse HEAD > upstream.pin
```

Move the pin only when the checks pass.

## What ties this to upstream's internals

No upstream file is edited, but code compiled through the IR has to behave exactly as upstream's does, so this project mirrors rules upstream does not promise to keep: when references are retained and released, the layout of the unwind table and of the string-literal pool, symbol names (`typeinfo_…`, `__sN`, routine names), field offsets and vtable slots, and the runtime's entry points. A new upstream commit can change any of them. `./tests/check.sh --self` is the guard: it compares the test programs against upstream and has the compiler rebuild itself, but it only sees the constructs the tests exercise. Where it can, the lowering declines instead of guessing: a routine whose literal or symbol upstream did not emit stays with upstream, and so does one where the lowering and upstream's own `ArcExprOwnsRef` disagree on who owns a value.

`tests/upstream-bugs/` holds programs that show defects met in upstream on the way.

The plan this follows, the state of each stage and the design notes (try regions, records, the heap and debugger checks) are in [docs/PIANO-IR-FRONTEND.md](docs/PIANO-IR-FRONTEND.md), in Italian.

## Registers

The cells a routine uses most live in machine registers: those a call preserves (`rbx`, `r12` to `r15`), and for a cell that holds nothing across a call `r10` and `r11`, which need no saving (`mir.live` works out which registers are live where). In a routine with a `try` only values that live in one block are promoted. A routine that starts by testing an argument and returns an argument or a constant one way gets that way ahead of its frame. `--mir-no-registers` keeps everything in the frame, to isolate a fault. Compiling the compiler takes 18.7 s of CPU with the IR routines against 22.5 s for upstream.

## How much of the IR's code the checks run

`./tests/suite.sh` builds upstream's own test suite twice, with upstream and through the IR, and requires the two runs to report the same, test by test. It reaches code the self-rebuild never runs (the arm64 backend, the Mach-O and PE writers, error paths). `--coverage` also counts the IR routines the suite executes, with `tests/ircoverage.sh` (gdb with Python) over the labels `blaise-mir --mir-symbols` prints.

## The compiler run other ways

`./tests/workloads.sh` runs upstream's compiler and the one built with IR routines with the same arguments (the other targets, incremental builds, dumps, faulty sources) and requires the same files, streams and exit code. `--coverage` lists the IR routines no workload runs.

## The front end, split by a program

`./tools/split-frontend.sh` writes upstream's `uSemantic.pas` (one class, 449 methods, 30,000 lines) and `uParser.pas` (one class, 127 methods, 8,000 lines) as twenty-six units in `target/split`: for each, a chain of classes with the original class on top, following the tables in `tools/split-semantic.rules` and `tools/split-parser.rules`. No method body is rewritten and upstream is not touched. It then proves the split changes nothing: the compiler built from the split units compiles the unsplit sources to the same bytes as upstream's, and with `--suite` upstream's tests report the same on it. It is a program and not a patch, to be run again when the pin moves. Needs `python3`.

`tools/split-class.py --suggest-order` looks for the order of the layers with the fewest methods called from a lower layer; the orders in the rules come from it (93 of 449 in the semantic pass, 13 of 127 in the parser). See sections 24 and 28 of the plan for what this measures and what it does not solve.
