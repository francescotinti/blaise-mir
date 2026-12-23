# blaise-mir

Code generator, assembler and linker for the Blaise Object Pascal compiler, around a mid-level IR. Blaise's front end, runtime and standard library are used unmodified from the `upstream/` submodule. Target: Linux x86-64.

## Hard rules

- Never edit a file under `upstream/` or `pascalscript/` (submodules).
- Upstream is the oracle: same program output, same heap block counts, same bytes where bytes are compared. Read upstream's code or its assembly (`--emit-asm`) before lowering a new form; do not guess its order of evaluation or of releases.
- Every accepted difference from upstream is documented: leaks freed in `docs/UPSTREAM.md` and `tests/heap-differences.txt`, debug descriptions in `docs/DEBUGGER.md`, the summary in `docs/STATUS.md`.
- A leak of upstream's is not reproduced (the IR frees it), except `Pointer(F())`, kept by decision.
- A form that is not verified against upstream is refused with `Unsupported('...')`, never approximated.
- Everything in the repository is in English: code comments, docs, commit messages.
- Commits follow upstream's `docs/coding-assistants.adoc`: a commit an assistant wrote a substantial part of ends with the one trailer `Assisted-by: AGENT_NAME:MODEL_VERSION` (`Assisted-by: Claude:claude-fable-5-2`). Never a `Co-Authored-By` or `Signed-off-by` line for an assistant, never a link to a session or transcript, never an author or committer identity other than the owner's. Only the owner signs off, and only the owner opens an issue, pull request or discussion upstream or comments there.
- One section per increment in `docs/DESIGN-LOG.md`; update `docs/STATUS.md` and the program counts in `docs/TESTING.md` and `docs/DEBUGGER.md` when they change.

## Commands

```sh
./build.sh                                   # builds target/blaise-mir with the pinned upstream compiler
./tests/unit.sh                              # unit tests of the IR and the lowering
PDR=/path/to/pdr ./tests/debug.sh            # debug records and pdr sessions against upstream's builds
./tests/check.sh --self && ./tests/own.sh    # hybrid and independent mode against upstream
target/blaise-mir --source p.pas --output p --mir-own --mir-report   # prints 'keep <routine>: <reason>' for each refusal
target/blaise-mir --source p.pas --mir-own --emit-asm                # assembly; --emit-mir for the IR
upstream/compiler/target/blaise --source p.pas --no-incremental --emit-asm   # upstream's assembly, to read
tests/heapcount.sh ./p                       # small-alloc large-alloc small-free large-free
target/blaise-mir --source p.pas --output p --mir-own --mir-opt     # optimiser, off by default; BLAISE_MIR_OPT=1 turns it on for every build a script makes
tools/measure.sh 3                           # code sizes and compile times of the three builds; idle machine only
```

The full chain (order and meaning in `docs/TESTING.md`) takes about an hour. Run all of it, plain and again with `BLAISE_MIR_OPT=1`, before a commit that changes `src/`. Two chains side by side need two copies of the repository, and the steps that open ports (`link.sh`, `suite.sh`, `workloads.sh`) must not overlap. Do not rebuild `target/blaise-mir` or edit `src/` and `tests/` while it runs.

## Layout

- `src/main/pascal/mir.lower*.pas`: AST to IR. One class in five levels: `TLowerBase` → `TLowerCalls` → `TLowerExpr` → `TLowerStmt` → `TLowering`. A call from a lower level to a higher one goes through a `virtual; abstract` method declared in the base.
- `mir.homes.pas`, `mir.live.pas`: frame cells, machine registers, liveness. `mir.emit.x86_64.pas`: IR to assembly; `rax` is the working register.
- `mir.opt.pas`: the optimiser's passes on the IR (addresses, block cleanup, jumps). With the switch off the code written must not change by a byte.
- `mir.encode.x86_64.pas`, `mir.obj.pas`, `mir.link.elf.pas`: assembler and linker, byte-identical to upstream's.
- `BlaiseMir.pas`: the driver. Modes: none (upstream only), `--mir` (hybrid: a refused routine keeps upstream's body), `--mir-own` (a refused routine fails the build).
- `tests/programs/`: one program per family of constructs; every check runs all of them. A new form gets a new program: check the name is free first.

## Gotchas

- Blaise is not FPC (`upstream/docs/coding-assistants.adoc` lists the differences): calls need `()` (`inherited Destroy()`), `Double` is not known in a procedural type (use `Float64`), a class that implements an interface is `class(TObject, IIntf)`, strings are 0-based.
- The program's main body lowers fewer forms than a routine does: put a test's code in a `procedure Run`.
- Baseline of `tests/heapcount.sh`: two blocks are never freed by any program (`37 0 35 0` is clean).
- `tests/debug.sh` leaves a session out only through its `SKIP` list, and only for a kind its comment describes; look at the diff before adding a name.
- blaise-mir compiles itself (`tests/selfhost.sh`): do not write what its own lowering refuses, such as an array index that may call (`Inc(A[F(X)])`); use a local.
- The assemblers (this one and upstream's) lack `testb` and three-operand `imulq` on a memory or non-`rax` source: check a new instruction form with `--mir-assemble FILE`.
- `Free` is a release, so any call may drop a reference: a retain/release pair around a call is never superfluous.
- Moving the pin (`docs/UPSTREAM.md`): copy the old `upstream/compiler/target/blaise` away first, build the new sources with it and then with the result (two steps, plain command line, no `--rtl-src`), or the "rebuilds upstream's compiler identically" checks fail; then build the programs of upstream's new tests in every mode to see what the move brought. The `pascalscript` submodule does not follow the pin: it moves only when that project changes, and `pascalscript-build/build.sh`, then `check.sh` with the test databases up, run it as a compile test.
- A test of a form with several parts (index and value, receiver and argument) must let one part change what another reads (`A[N] := Bump()` where `Bump` changes `N`): equal output proves nothing about the order otherwise. Upstream decides the order with `ExprMayCall`.
- A new program in `tests/programs/` also goes in the list of `tests/check.sh`; one made of several units goes in `tests/units/` and in the loop of `tests/own.sh`.
- In the chain's output `ok  suite: … FAIL (N tests, 1 failures)` is a pass: the one failure is upstream's too. Count the lines that start with `ok` (63 with every line of every step kept) and look for lines that start with `FAIL`.
- A debug session can differ by where the pointer or a window happens to be; so can upstream's GUI tests. Repeat before concluding.
- BlaiseUI's `platform-x11` tests send XTEST input to fixed screen points: in a Wayland session it reaches the real desktop. Run them on an X server of their own: `Xvfb :99 -screen 0 1280x800x24 -nolisten tcp`, then `env -u WAYLAND_DISPLAY -u XAUTHORITY DISPLAY=:99 dbus-run-session -- RUNNER`.
- To show that a call added under gdb is what makes a test pass, run the same breakpoints without the call as a control.
- Before a pin move, list what touches generated code: `git -C upstream log --oneline OLD..NEW -- compiler/src/main/pascal/blaise.codegen*.pas`. No commit there means no lowering work; otherwise read each diff first. The pin may be a release tag.
- After a lowering change, replay the four outside projects in `--mir-own` before the full chain: they reach forms no test program has (29 of 65 builds were refused at v0.17.0 while the chain was green).
- Run `tests/debug/one.sh` on a new program before starting the chain: a session that differs fails `debug.sh` forty minutes later.
- A `[Weak]` place is a box in the runtime's table: read with `_WeakLoad`/`_WeakLoadIntf`, written with `_WeakAssign*`, never as a plain word. Upstream's `ExprMayCall` is true for such a read.
- The weak table's own allocations depend on object addresses, so they differ between two builds that free differently: `tests/weakallocs.sh` counts them, and `check.sh` sets them apart for the compiler.
- Heap counts of a program that starts threads change from run to run: compare its output only.
