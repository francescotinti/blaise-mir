# Usage

## Building

Requirements: `git`, `pasbuild`, and a Blaise compiler binary to bootstrap the first build. `gdb` (with Python) is needed by the heap-count and coverage checks, `python3` by the front-end splitting tool.

```sh
git submodule update --init
BOOTSTRAP=/path/to/blaise ./build.sh
```

`build.sh` builds the upstream compiler at the pinned commit (`upstream/compiler/target/blaise`), then uses it to build `target/blaise-mir`. `BOOTSTRAP` is needed only while the upstream compiler has not been built; `./build.sh --rebuild-upstream` builds it again.

Once built, blaise-mir can build itself without upstream's binary:

```sh
target/blaise-mir --mir-own --source src/main/pascal/BlaiseMir.pas \
  --unit-path src/main/pascal \
  --unit-path upstream/compiler/src/main/pascal \
  --unit-path upstream/stdlib/src/main/pascal \
  --rtl-src upstream/compiler/src/main/pascal \
  --output blaise-mir-2
```

## Modes

| Mode | Code and data | Assembler and linker | Use |
|---|---|---|---|
| *(no flag)* | upstream | upstream | reference: what upstream alone builds |
| `--mir` | upstream's module, with each routine the IR covers spliced over upstream's body | upstream | hybrid; a routine the lowering refuses keeps its upstream body |
| `--mir-own` | blaise-mir | blaise-mir | the independent path; a routine the lowering refuses is a compile error |

```sh
target/blaise-mir --source prog.pas --output prog              # upstream only
target/blaise-mir --source prog.pas --output prog --mir        # hybrid
target/blaise-mir --source prog.pas --output prog --mir-own    # independent
```

## Options

General:

| Option | Meaning |
|---|---|
| `--source FILE` | the program (required) |
| `--output FILE` | the executable |
| `--unit-path DIR` | where units are looked for; repeatable |
| `--rtl-src DIR` | the runtime's sources (default: `$BLAISE_RTL_SRC`, else where upstream's driver finds them: `target/blaise.cfg`, written by `build.sh`) |
| `--static` | a freestanding executable; an error if the program binds C libraries |
| `--dynamic` | a position-independent executable linked against libc |
| `--lib-path DIR`, `-Fl DIR` | where shared libraries are looked for, ahead of the system directories |
| `--emit-asm` | print the module's assembly |
| `--debug-opdf` | OPDF debug information for `pdr`; see [DEBUGGER.md](DEBUGGER.md) |
| `--debug` | leak tracking: at exit the program lists what it never gave back; links against libc, as upstream's does; see [DEBUGGER.md](DEBUGGER.md#the-leak-report) |

Without `--static` or `--dynamic` the link follows upstream's policy: static when it can be, dynamic when the program binds C libraries or needs a C symbol the runtime does not define, with a note on stderr.

Inspecting the IR:

| Option | Meaning |
|---|---|
| `--mir-report` | which routines went through the IR and why the others did not |
| `--list-routines` | every routine found in the module |
| `--emit-mir` | print the IR; with `--mir-only NAME`, of one routine |
| `--mir-symbols` | print the label of every routine the IR wrote (for the coverage check) |

Checking against upstream:

| Option | Meaning |
|---|---|
| `--mir-check-asm` | also assemble with upstream's assembler; fail unless the object is the same bytes |
| `--mir-check-link` | also link with upstream's linker; fail unless the executable is the same bytes (both are left as `OUT.mine` and `OUT.up`) |
| `--mir-assemble FILE.s [FILE.o]` | assemble a text both ways and compare |
| `--mir-link PROGRAM OBJECT...` | link objects both ways and compare |

Finding a fault:

| Option | Meaning |
|---|---|
| `--mir-range FROM UPTO` | only these routines go through the IR (hybrid mode): bisect to the one behind a difference |
| `--mir-opt` | run the optimiser (off by default; never on with `--debug-opdf`); see section 104 of the [design log](DESIGN-LOG.md) |
| `--mir-no-registers` | keep every value in the frame |
| `--mir-no-made` | leave the routines a backend makes up to upstream |
| `--mir-data` | write the classes' and interfaces' data here and report every block that differs from upstream's text (what `tests/data.sh` runs) |

Internal:

| Option | Meaning |
|---|---|
| `--mir-unit` | the source is a unit; write only its object. Used to build the runtime. |

## Environment

| Variable | Meaning |
|---|---|
| `BLAISE_MIR_UPSTREAM` | the upstream compiler binary, when a mode needs it (default: `upstream/compiler/target/blaise` beside the binary) |
| `BLAISE_RTL_SRC` | the runtime's sources |
| `BLAISE_RTL_CACHE` | where compiled runtime objects are kept (default: `rtl/` beside the binary) |
| `BLAISE_MIR_OPT` | `1` is `--mir-opt` on every command line: it runs a check written for the plain build over the optimised one |

## The runtime cache

The first `--mir-own` build compiles the runtime's units, one process each, into `<cache>/mir/<target>-<compiler key>-<source key>/`. There is one set for static programs and one for dynamic ones. An object is rebuilt when it is older than any runtime source or than the blaise-mir binary.
