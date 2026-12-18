# blaise-mir

Code generator, assembler and linker for the Blaise Object Pascal compiler, around a mid-level IR. Blaise's front end, runtime and standard library are used unmodified from the `upstream/` submodule. Target: Linux x86-64.

## Hard rules

- Never edit a file under `upstream/` or `pascalscript/` (submodules).
- Upstream is the oracle: same program output, same heap block counts, same bytes where bytes are compared. Read upstream's code or its assembly (`--emit-asm`) before lowering a new form; do not guess its order of evaluation or of releases.
- Every accepted difference from upstream is documented: leaks freed in `docs/UPSTREAM.md` and `tests/heap-differences.txt`, debug descriptions in `docs/DEBUGGER.md`, the summary in `docs/STATUS.md`.
- A leak of upstream's is not reproduced (the IR frees it), except `Pointer(F())`, kept by decision.
- A form that is not verified against upstream is refused with `Unsupported('...')`, never approximated.
- Everything in the repository is in English: code comments, docs, commit messages.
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
```

The full chain (order and meaning in `docs/TESTING.md`) takes 45 to 55 minutes. Run all of it before a commit that changes `src/`. Do not rebuild `target/blaise-mir` or edit `src/` and `tests/` while it runs.

## Layout

- `src/main/pascal/mir.lower*.pas`: AST to IR. One class in five levels: `TLowerBase` → `TLowerCalls` → `TLowerExpr` → `TLowerStmt` → `TLowering`. A call from a lower level to a higher one goes through a `virtual; abstract` method declared in the base.
- `mir.homes.pas`, `mir.live.pas`: frame cells, machine registers, liveness. `mir.emit.x86_64.pas`: IR to assembly; `rax` is the working register.
- `mir.encode.x86_64.pas`, `mir.obj.pas`, `mir.link.elf.pas`: assembler and linker, byte-identical to upstream's.
- `BlaiseMir.pas`: the driver. Modes: none (upstream only), `--mir` (hybrid: a refused routine keeps upstream's body), `--mir-own` (a refused routine fails the build).
- `tests/programs/`: one program per family of constructs; every check runs all of them. A new form gets a new program: check the name is free first.

## Gotchas

- Blaise is not FPC (`upstream/docs/coding-assistants.adoc` lists the differences): calls need `()` (`inherited Destroy()`), `Double` is not known in a procedural type (use `Float64`), a class that implements an interface is `class(TObject, IIntf)`, strings are 0-based.
- The program's main body lowers fewer forms than a routine does: put a test's code in a `procedure Run`.
- Baseline of `tests/heapcount.sh`: two blocks are never freed by any program (`37 0 35 0` is clean).
- `tests/debug.sh` leaves a session out only through its `SKIP` list, and only for a kind its comment describes; look at the diff before adding a name.
- A debug session can differ by where the pointer or a window happens to be; so can upstream's GUI tests. Repeat before concluding.
