# Status

As of 23 December 2026, against upstream `v0.17.0` (commit `a95836ec`). Target: Linux x86-64 only.

## What works

In `--mir-own` mode nothing of upstream's backend, assembler or linker takes part in a build:

| Stage | Written here | How it is checked |
|---|---|---|
| Code | Every routine is lowered from upstream's AST to the IR and emitted as x86-64 assembly, including generic instances, nested routines, closures, `main`, unit initialisation and the routines a backend makes up (field cleanup, interface thunks). | Same output as upstream's build and the same heap block counts, but for the blocks upstream leaks and blaise-mir frees (declared program by program), for 196 test programs, the compiler and both upstream test suites. |
| Data | String pool, type information, vtables, interface tables, published-method tables, globals, thread variables, unwind tables, imports. | Block by block against upstream's assembly text (`tests/data.sh`). |
| Assembler | `mir.encode.x86_64`, `mir.obj`: assembly text to an ELF object. | Byte-identical to upstream's assembler on the same text. |
| Linker | `mir.link.elf`: static executables and position-independent executables linked against libc and other shared libraries. | Byte-identical to upstream's linker on the same objects. |
| Runtime | Upstream's runtime sources, compiled by blaise-mir (`--mir-unit`), cached beside the binary. | Same global definitions as upstream's objects; programs run the same. |
| Debug information | `--debug-opdf`: lines, routine extents and the place of every variable, handed to upstream's OPDF writer; the routines in upstream's order. See [DEBUGGER.md](DEBUGGER.md). | Upstream's records but for ten listed cases; 142 `pdr` sessions print the same as on upstream's builds (`tests/debug.sh`). |
| Leak report | `--debug`: every object made by name is told to the runtime's leak tracker with its unit and line, in all three modes; the program is linked for the loader by blaise-mir's own linker. See [DEBUGGER.md](DEBUGGER.md#the-leak-report). | The runtime's tracker (compiled here from upstream's source). |
| Self-hosting | blaise-mir compiles itself; generations 2 and 3 are the same file. | `tests/selfhost.sh`, with no upstream binary reachable. |

Numbers from the last full run:

- the Blaise compiler: 4547 routines through the IR, none left to upstream; built this way it rebuilds itself byte-identically to upstream's binary;
- the standard library's tests: 1241 tests pass, the same as upstream's build;
- the compiler's tests: 6642 tests, 1 failure — the same failure in upstream's own build;
- 33 compiler workloads (other targets, incremental builds, dumps, faulty sources) write the same files, streams and exit codes.
- programs from outside this repository, built in `--mir-own` mode: [pascalscript](https://github.com/francescotinti/pascal-server-pages), used as a compile test, and four other Blaise projects (65 builds, none with a routine refused), whose test runners print what upstream's builds of them print (design log, sections 102 and 103).

## What does not

- **Not every form of the language.** A construct the lowering has not been checked against upstream for is refused, never approximated: in `--mir-own` mode the build stops and names the routine and the reason (`--mir-report`); in hybrid mode the routine keeps upstream's body. Nothing is refused in the compiler, the standard library, the test suites or the projects named above. Forms known to be refused: a nested routine whose closures use `Self`; a closure that shares a record or an array of its routine; a routine that declares types of its own; a static array passed or returned by value; the address of a byte of a string that is a record's field; a class-level array constant (design log, section 112, from running the programs of upstream's newest tests); an assignment to another unit's variable written with the unit's name (`Unit.X := 1`) and `Unit.O.Free()` (section 113); `SetLength` of a dynamic array of dynamic arrays; a record that has a fixed array of strings as a field; a local fixed array of fixed arrays of strings; an element of a dynamic array that is itself an element of a fixed array in a field of `Self`, when the outer index is a call (section 114); a `for … in` whose loop variable is a module-level variable; `Inc` of a static variable; an element written in a static array variable (section 115); of weak references (section 117): a `[Weak]` module-level or static variable, a `[Weak]` local of interface type, an assignment to a `[Weak]` or `[Unretained]` variable that is not a field, a `[Weak]` field of a generic record; `ClassName` and `ClassType` of a class reference; the `ClassCreate` built-in.
- **The order of evaluation inside a statement** has been read against upstream's backend for element writes only, where it was found to differ and was corrected (design log, section 114). For the other statements whose parts may run code it rests on the checks: the same output in every test program, the compiler, the suites and the projects.
- **Variables in hybrid-mode debug builds.** With `--mir --debug-opdf` upstream writes the OPDF data and blaise-mir adds line records for the routines it replaces; the variables of those routines are not described. In `--mir-own` mode they are.
- **Other targets.** arm64, macOS and Windows are not started, and the driver has no `--target` option: it builds for the host.
- **GOT-relative relocations** in the linker (`GOTPCREL`). Neither the generated code nor the runtime uses them; an object that does is refused.
- **Incremental builds.** The driver follows the whole-program path only: every unit is analysed and generated into one module. Prebuilt unit objects on the search path are not used.
- **Optimisation.** Without `--mir-opt` the IR has a register promotion pass, a liveness analysis and a few instruction-selection rules, and the code is about 20% larger than upstream's. `--mir-opt` (off by default; design log, sections 104 to 110) folds addresses into instructions, cleans up each block, places the registers by a linear scan and simplifies the jumps; it found no retain/release pair it could prove superfluous. With it the Blaise compiler's code is 27% smaller than upstream's build of it. Speed, measured on few programs: the Blaise compiler compiling itself takes 29% less processor time built by `--mir-own` and 36% less with `--mir-opt` than built by upstream (section 117); at the pin before (section 115) the two test runners of other projects that run long enough to measure gain 12% to 15% and 21% to 24%; one is 1% to 3% slower.

## Known differences from upstream

- **blaise-mir frees what upstream leaks.** In eight forms upstream's code never releases a string, an object or an array: a temporary read in a condition, `UpCase` and `PChar` of a call's result, a subscript whose index runs code, the message of a built-in `raise` (design log, section 82), a list of records written for an open-array parameter beside other arguments (section 100), the string an inherited method returns (section 101), and the string a call returns given as the index of an indexed property (section 117). Two more were corrected upstream in `v0.17.0`: a `raise` that reads through a call's result, and the closure a field held when one a call returns is written over it. The IR releases them. Output is the same unless a destructor prints; heap counts differ by those blocks; the `--debug` report is shorter. The list, the one leak still reproduced (`Pointer(F())`) and the reason are in [UPSTREAM.md](UPSTREAM.md#leaks-what-blaise-mir-does); the programs and the block counts are in `tests/heap-differences.txt`.
- **Runtime objects are not byte-identical to upstream's.** They define the same symbols and behave the same, but upstream's backend emits a few calls the IR does not need (a divide-by-zero check on a constant divisor, `_OrdAt` on a literal).
- **Debug information is not identical to upstream's.** Where upstream describes a variable wrongly or not at all (ten cases, among them a record `Result` and `Self` in a record's method), blaise-mir describes it. The list, with examples, is in [DEBUGGER.md](DEBUGGER.md).

## What stays upstream's, by design

Lexer, parser, semantic analysis, unit loading, and the sources of the runtime and the standard library. An own front end or runtime is out of scope.

## Open decisions

- Whether, and how, to offer any of this upstream. Nothing has been proposed or sent.
- How often to move the upstream pin: see [UPSTREAM.md](UPSTREAM.md).
