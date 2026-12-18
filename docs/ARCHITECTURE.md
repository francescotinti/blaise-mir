# Architecture

## The pipeline

```
source ─▶ upstream front end ─▶ AST + symbols
                                   │
                    mir.lower*     ▼            one function per routine
                                  IR  ◀── mir.synth (routines no declaration stands for)
                    mir.verify     │
                    mir.arc        │            drop retains/releases that can do nothing
                    mir.live       │            liveness
                    mir.homes      │            registers or frame slots
                    mir.emit.x86_64▼
                              assembly text ◀── mir.data (type info, vtables, strings, globals)
                    mir.encode.x86_64 + mir.obj
                                   ▼
                              ELF object  +  runtime objects (same pipeline, --mir-unit)
                    mir.link.elf   ▼
                              executable
```

The driver, `BlaiseMir.pas`, runs upstream's unit loader and semantic analysis through their public units, following upstream's whole-program path: every unit of the program is analysed and generated into one module.

## Two ways to use the IR

**Hybrid (`--mir`).** Upstream's backend generates the whole module. `mir.splice` finds every routine in that assembly text and replaces the body of each routine the lowering covers with the IR's; `mir.unwind` rewrites upstream's unwind table to match. A routine the lowering refuses keeps upstream's body, and the reason is reported. This is how the IR grew: one construct at a time, always with a working compiler, always comparable with upstream routine by routine.

**Independent (`--mir-own`).** Upstream's backend is never called. The module — code, data, string pool, unwind table, imports — is written here, assembled here and linked here. A routine the lowering refuses is a compile error.

The hybrid mode remains as a diagnostic tool: it tells which constructs are missing after upstream moves, and `--mir-range` bisects a behavioural difference down to one routine.

## The rule everything follows

Code from the IR behaves **exactly** as upstream's: the same output, the same number of heap blocks allocated and freed, the same moments of retain and release — including the places where upstream leaks. This is what makes upstream usable as an oracle, and it is why most of the lowering was written with upstream's assembly for the same construct open beside it.

Where the lowering cannot be sure, it refuses instead of guessing. It also asks upstream's own ownership rule (`ArcExprOwnsRef` in `blaise.codegen`) for every managed expression and refuses the routine if the two disagree.

## The IR

A function is a list of basic blocks of three-address instructions over virtual registers, typed as integers of each width, pointers, and 32- and 64-bit floats. Reference counting is explicit: retains and releases are instructions, so that a pass can reason about them. `try` regions are explicit too, and a frame compiled through the IR releases what it owns when an exception passes through it.

The IR has a textual form (`mir.print`, `mir.parse`; the format is described at the top of `mir.instr.pas`) and a verifier (`mir.verify`) that runs on every function.

## Source units

All in `src/main/pascal`, about 26,000 lines.

| Unit | What it does |
|---|---|
| `BlaiseMir.pas` | the driver: options, the walk over the program's routines, the three modes, the build of the runtime, the link |
| `mir.types`, `mir.instr`, `mir.build` | the IR and its builder |
| `mir.print`, `mir.parse`, `mir.verify` | textual form and verifier |
| `mir.lower` | AST to IR: entry point, and the list of what is covered |
| `mir.lower.base` | state of a routine being lowered; loads and stores with their reference counting; temporaries that hold owned values |
| `mir.lower.calls` | receivers, arguments, methods, constructors, built-in routines |
| `mir.lower.expr` | fields, array elements, operators, strings |
| `mir.lower.stmt` | assignments, loops, `case`, `try`, `raise` |
| `mir.synth` | routines no declaration stands for (field cleanup, element release, interface thunks), built straight in the IR |
| `mir.arc` | removes retains and releases of values known to be immortal or nil |
| `mir.opt` | the optimiser's switch (`--mir-opt`) and its passes; without the switch the code written is what it was before the optimiser existed |
| `mir.live`, `mir.homes` | liveness; which values live in machine registers and which in the frame |
| `mir.emit.x86_64` | IR to x86-64 assembly text |
| `mir.data` | the data that describes classes and interfaces, written from the declarations in upstream's layout |
| `mir.splice`, `mir.unwind` | hybrid mode: routine replacement in upstream's text, unwind-table rewriting |
| `mir.encode.x86_64`, `mir.obj` | assembler: instruction encoding and the ELF object writer |
| `mir.link.elf` | linker: static and dynamic (PIE) executables |
| `mir.link.libs` | which shared-library names a dynamic program asks the loader for |

Unit tests are in `src/test/pascal`; whole-program test sources in `tests/programs`.

## Registers

The values a routine uses most live in machine registers: those a call preserves (`rbx`, `r12`–`r15`), and, for a value that holds nothing across a call, `r10` and `r11`, which need no saving. In a routine with a `try` only values that live within one block are promoted. A routine that starts by testing an argument and returns an argument or a constant one way gets that path ahead of its frame. `--mir-no-registers` keeps everything in the frame, to isolate a fault.

## The assembler and the linker

Both mirror upstream's, decision for decision, so that their output can be compared byte for byte: the same instruction encodings and relaxation, the same section and symbol order, the same layout of the executable, the same PLT, GOT, hash table and dynamic section. A text the assembler does not know, or an object the linker cannot handle, is refused, never guessed.

## The front end, split by a program

Not part of the compiler path; an experiment on upstream's front end.

`./tools/split-frontend.sh` writes upstream's `uSemantic.pas` (one class, 449 methods, 30,000 lines) and `uParser.pas` (one class, 127 methods, 8,000 lines) as twenty-six units in `target/split`: for each, a chain of classes with the original class on top, following the tables in `tools/split-semantic.rules` and `tools/split-parser.rules`. No method body is rewritten and upstream is not touched. It then proves the split changes nothing: the compiler built from the split units compiles the unsplit sources to the same bytes as upstream's. It is a program and not a patch, to be run again when the pin moves.

`tools/split-class.py --suggest-order` looks for the layer order with the fewest methods called from a lower layer. See sections 24 and 28 of the [design log](DESIGN-LOG.md).
