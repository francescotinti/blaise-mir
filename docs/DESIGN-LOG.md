# Design log

The working log of blaise-mir, in the order things happened: the plan, each increment, what was measured, what went wrong and what was corrected. Later sections correct earlier ones; they are not rewritten, so read a number together with the section that follows it. For the current state see [STATUS.md](STATUS.md).

Sections 1–87 were written in Italian and translated; the original is in [it/PIANO-IR-FRONTEND.md](it/PIANO-IR-FRONTEND.md). New sections are added here, in English.

---

# Plan: mid-level IR and modular front-end, without a fork

Date: 15 December 2026
Base: Blaise `4b1f5ce3` (master aligned with origin on 15 December 2026)
Reference: `VALUTAZIONE-BLAISE.md` (in the local clone of Blaise, not in this repository), weaknesses 1, 2 and 5; phases 2 and 3 of the roadmap.

Status of the claims: what is marked **verified** was read in the code at this commit. The points marked **to be proven** were closed by the stage 0 spike: the outcome is in section 9 and takes precedence over the text of the earlier sections.

## 1. The constraint and the basic choice

The constraint is to have no fork and not to reapply patches after every pull. A single rule follows: **no upstream file is modified**. All the work lives in a separate repository that uses the compiler's sources as a library.

This is already a use the author intends (verified):

- `tools/blaise-guard/project.xml` puts `../../compiler/src/main/pascal` in the unit path and uses `uLexer`, `uParser`, `uAST` "so it always analyses the grammar the compiler currently accepts (no vendored, drifting copy)".
- `tools/bif-coverage` and `tools/flag-coverage` do the same.
- `CONTRIBUTING.adoc` (11 December) says that libraries that build on Blaise are to be developed in separate repositories.

Consequence: a pull can no longer produce conflicts. The risk changes nature: when upstream modifies `uAST` or `uSymbolTable`, our code may fail to compile or give different results. This is handled with a pin and an automatic test (section 6), not with manual merges.

### Alternatives discarded

| Alternative | Why not |
|---|---|
| Fork with periodic rebase | 78 commits in three days, concentrated in `uSemantic.pas` and in the two backends: continuous conflicts |
| Patch series (quilt, `git am`) | Same problem, moved from git to manual work |
| Units with the same name placed earlier in the path (shadowing) | It is a copy of the upstream file: it goes stale at every commit |
| Proposing the IR to the author right away | `CONTRIBUTING` today accepts only discussions and small fixes; an IR is "large (multi-month)" even for him (`docs/future-improvements.adoc`, "A real MIR") |

## 2. What upstream offers as hook points

Verified at `4b1f5ce3`:

- **The AST leaves semantic analysis already annotated.** The nodes carry `ResolvedType`, `ResolvedMethod`, `ResolvedDecl`, `ResolvedEmitName`, `ResolvedProcType` and the like (over 40 fields in `uAST.pas`). It is the contract that upstream's backends consume, so it is also the natural input of the IR.
- **Public API of the semantic analyser**: `TSemanticAnalyser.Analyse`, `AnalyseUnitForExport`, `AnalyseUnitInterface`/`AnalyseUnitImplementation`, `GetSymbolTable`.
- **Unit loading**: `TUnitLoader.LoadAll` returns the units in dependency order.
- **Callable internal assembler**: `AssembleToObject(AAsmText, AOutputPath)` and `AssembleToBytes` in `blaise.assembler.x86_64`.
- **Reusable link**: `GetDriver(bkNative).LinkProgram(AIRFile, AOutputFile, AOpts, AExtraObjects)`.
- **ARC and ABI decisions already outside the backends**: `blaise.codegen.pas` (`ArcExprOwnsRef`, `ArcScopeExitReleaseKind`, `RecretClassify`, `CodegenMangle`) and `blaise.codegen.arcshapes.pas` (`TConstArgMode`, `CollectAddressTaken`). The IR reuses them instead of rewriting them.
- **Open target registry**: `TTargetRegistry.Register` is indexed by name and the last registration wins; `TTargetToolkit.MakeBackend` is virtual.

Obstacles, also verified:

- **The driver is not a library.** The load-analyse-generate-link sequence lives in `Blaise.pas` (2,079 lines, a `program` file). We need a driver of our own, smaller.
- **`TBackendKind = (bkNative)` is a closed enum**: a second driver cannot be registered without touching upstream. The hook therefore goes through the target registry or through our own driver, not through `--backend`.
- **No `{$I}`** (ADR-0115): a class cannot be split into included files.
- **The AST nodes have no `Accept`**: `blaise-guard` wrote its own walker (`guard.ast.walker.pas`).

## 3. Proposed architecture

A new repository, working name `blaise-mir`, next to the clone (`~/IdeaProjects/blaise-mir`), with upstream as a submodule fixed at a commit.

```
blaise-mir/
  upstream/                  submodule graemeg/blaise, fixed by upstream.pin
  project.xml                unitPaths: src/main/pascal, upstream/compiler/src/main/pascal,
                             upstream/stdlib/src/main/pascal
  src/main/pascal/
    BlaiseMir.pas            driver: options, loading, semantic analysis, IR, emission, link
    mir.types.pas            IR types
    mir.instr.pas            instructions, blocks, functions, module
    mir.build.pas            builder (API used by the lowering)
    mir.print.pas            textual format (--emit-mir) and reader for the tests
    mir.verify.pas           well-formedness verifier
    mir.visit.pas            dispatch by AST node class (table, no chains of is)
    mir.lower.decl.pas       routines, parameters, locals, frame
    mir.lower.stmt.pas       statements and control flow
    mir.lower.expr.pas       expressions
    mir.lower.call.pas       calls, conventions, aggregate return
    mir.lower.arc.pas        retain/release, cleanup at end of scope
    mir.lower.exc.pas        try/except/finally
    mir.opt.*.pas            optimisation passes (stage 5)
    mir.emit.x86_64.pas      x86-64 instruction selection
    mir.emit.arm64.pas       arm64 instruction selection
    mir.splice.pas           per-routine substitution in upstream's assembly
  src/test/pascal/           unit tests on the IR and differential tests
  tools/ast-coverage/        guard: every class of uAST has a lowering case
```

### 3.1 The IR

- **Form**: three-address, typed, functions made of basic blocks with an explicit terminator. Unlimited virtual registers plus named stack slots. Not SSA at the start: it is built in stage 5, when the optimisations need it.
- **Types**: `i8 i16 i32 i64 f32 f64 ptr`, plus aggregates described by size, alignment and map of the managed fields. The source type (`TTypeDesc`) stays attached as an annotation for debug and ARC.
- **Generic instructions**: arithmetic, comparison, conversion, `load`/`store`, `addr` of slot/global/field/element, direct, indirect, virtual (vtable slot) and interface (itab) `call`, `br`, `condbr`, `switch`, `ret`.
- **Instructions that carry Blaise's semantics**, the point where the IR pays off:
  - `retain v, kind` / `release v, kind`, with `kind` taken from `TArcReleaseKind`. They are instructions and not calls, so a pass can delete the pairs.
  - `boundscheck idx, len` (ADR-0134, ADR-0144, ADR-0145), removable when proven.
  - `try_enter`/`try_leave`/`landing` as regions: the backend translates them into setjmp/longjmp today, into tables tomorrow, without touching the lowering.
  - The arguments of `call` already carry the ABI class (upstream's `RecretClassify` and `TConstArgMode`), so aggregate return is decided only once.
- **Textual format** that is stable and re-readable: the IR tests are expected text against produced text, like upstream's assembly tests.

### 3.2 Migration by routine, not by program

Rewriting in one go everything the backends emit (typeinfo, vtables, itabs, unit init, OPDF, unwind tables) would mean redoing 30,000 lines before seeing a program run. The proposal is a *strangler* at routine level:

1. upstream generates the assembly of the whole program, as today;
2. for every routine whose body uses only constructs the IR already covers, `blaise-mir` generates the body from the IR;
3. `mir.splice` replaces the body of those routines in the text and leaves everything else intact (metadata included);
4. the resulting text goes to upstream's assembler and linker.

The names match because `ResolvedEmitName` is computed by the semantic analyser and is in the AST. Every program therefore stays executable from day one, and coverage grows one construct at a time, with a measurable percentage (routines that went through the IR out of the total). A `--mir-only=<routine>` option and a `--mir-skip=<routine>` option serve to bisect defects.

**To be proven**: that the boundaries of a routine in upstream's assembly can be recognised reliably (entry label, directives, local literals, associated unwind table). If they cannot, the alternative is to generate a second object with the IR routines and discard the duplicates at link time.

### 3.3 Emission

- **First**: the two `mir.emit.*` produce textual assembly and reuse `AssembleToObject`. No duplication of the assembler.
- **Later** (stage 6): direct binary emission, that is, weakness 2 of the assessment. It requires an instruction-level API of the assembler that is not public today (`EncodeInstruction` is in the implementation section): either the author exposes it, or we write an encoder of our own. It is the first point at which it is worth asking upstream for something.

## 4. A non-monolithic front-end

Here it must be said clearly: **splitting `uSemantic.pas` means modifying `uSemantic.pas`**. Without a fork it cannot be done on the file; three things can be done, in order of usefulness.

### 4.1 Making everything downstream modular (ours, right away)

- `mir.visit`: dispatch by node class through a table, built once. For our code it replaces the chains of `is` (387 in the x86-64 backend, 371 in arm64, 508 in the semantic analyser).
- The lowering is divided by area from the start (declarations, statements, expressions, calls, ARC, exceptions): no file above 2,000 lines, no procedure above 150, as a rule verified by a test.
- The backends are reduced to instruction selection: the logic duplicated today in the two backends exists only once, in the lowering.

Upstream's front-end stays monolithic inside, but it becomes a box with a well-defined output (annotated AST) and a single structured consumer.

### 4.2 A decomposition map, kept as a program and not as a patch

`TSemanticAnalyser` has 449 methods in 30,186 lines. The prefixes already give the boundaries (verified):

| Proposed component | Methods today | Approx. |
|---|---|---|
| Analysis of declarations, statements, expressions | `Analyse*` | 84 |
| Type resolution | `Resolve*`, `Infer*`, `Same*`, `Retype*` | 34 |
| Table and visibility | `Lookup*`, `Find*`, `Define*`, `Register*` | 31 |
| Checks and rejections | `Check*`, `Reject*`, `Validate*`, `Warn*` | 36 |
| Generics | `Instantiate*`, `Subst*`, `Bind*` | 21 |
| Constants | `Const*`, `Fold*`, `Eval*` | 17 |
| Cross-references | `Note*` | 13 |
| AST rewrites | `Lower*` | 12 |

Since `{$I}` does not exist, the split requires collaborating classes with a shared context (symbol table, current unit, diagnostics), not included files.

The map is written as a **transformation script** (`tools/split-semantic`): it reads `uSemantic.pas` at the fixed commit, moves the methods by name according to a table of rules, and generates the split units in a build folder. The methods that no rule covers stay in the core, so a new upstream method does not break the script. Not being a patch, it does not need realigning: it is rerun. The proof that it does not change behaviour is upstream's own: fixpoint and `TestRunner`.

It serves two purposes: measuring how mechanical the split really is (the shared private fields will tell where it is not) and having, at any moment, a proposal up to date with the latest master to show the author.

### 4.3 Taking it to upstream (the author's, when he wants)

`CONTRIBUTING` asks for: discussion before code, requests under 1,500 lines, a single topic per request, green fixpoints on every platform. The split of 4.2 lends itself to this: one component per request, no change of behaviour. A Discussion is opened with the map and the numbers; if the author accepts, the script produces the series.

What remains the author's, and outside this plan: the structural identity of generics (#171) and error recovery. They are behaviour changes inside the semantic analyser and cannot be made from outside.

## 5. Stages

The durations are estimates for one person working part-time with assistance, to be revised after stage 0.

| Stage | Content | Exit criterion | Estimate |
|---|---|---|---|
| 0. Spike | Repository, submodule, minimal driver that loads, analyses and links reusing upstream without generating anything of its own; test of the routine boundaries in the assembly; test of `Register` on the target registry | A hello world compiled by `blaise-mir` identical to upstream's; the three "to be proven" points closed | 1 week |
| 1. IR | `mir.types`, `mir.instr`, `mir.build`, `mir.print`, `mir.verify`, with tests | Hand-written IR printed, re-read and verified | 2 weeks |
| 2. First slice | Routines with only integers, locals, `if`/`while`/`for`, direct calls; x86-64 emission; splice | Fibonacci and the arithmetic loop of the benchmarks go through the IR with equal output | 3 weeks |
| 3. Coverage | Strings and ARC, records and aggregates, arrays with checks, classes and virtual calls, interfaces, exceptions, closures, instantiated generics | 90% of the compiler's routines go through the IR; differential suite green | 2-3 months |
| 4. arm64 | `mir.emit.arm64` | Same suite on macOS arm64 | 3-4 weeks |
| 5. Optimisations | SSA, deletion of retain/release pairs, elimination of proven checks, common linear-scan register allocation | Fewer calls to `_StringRelease` in the self-compilation (about 350 million today according to upstream); Fibonacci below FPC `-O2` | 2 months |
| 6. Autonomy | Metadata from the IR, binary emission, no splice | The compiler compiled entirely from the IR compiles itself and stage 2 is equal to stage 3 | 2 months |

The split of the front-end (4.2) is independent and can start after stage 1; it is worth about two weeks.

## 6. Following upstream without patches

- `upstream.pin` contains the upstream commit on which `blaise-mir` is green. It is the same scheme as `toolchain.version` in the Pascal Server Pages project.
- **Compiler used to build**: the one produced by the fixed commit (`pasbuild compile -m blaise-compiler`), not a release. The sources of master may use constructs more recent than 0.16.2.
- **Nightly job**: it moves the submodule to `origin/master`, rebuilds the compiler, rebuilds `blaise-mir`, runs the suite. If it is green, it updates the pin by itself. If it is red, the pin stays where it is and a report remains: which unit does not compile or which program diverges.
- **Differential suite**: every program is compiled twice, by upstream and by `blaise-mir`; output and exit code are compared. The corpus is the programs of upstream's e2e tests (`compiler/src/test/pascal/cp.test.e2e.*.pas`, extracted from the text blocks), `tests/integration` and the compiler itself.
- **Guard on the shape of the AST** (`tools/ast-coverage`, modelled on `tools/bif-coverage`): it reads `uAST.pas` and fails if a node class or a `Resolved*` field has no case in the lowering. A new upstream node becomes a line in a list, not a silent error.
- **Safe degradation**: a routine with a node the IR does not know stays with upstream's backend (3.2). An upstream change therefore lowers the coverage percentage; it does not break programs.

Expected cost to budget for: at upstream's current pace, a few hours a week to realign the lowering. It is forward work on our own code, not conflict resolution.

## 7. Towards upstream

- Open a Discussion after stage 2, with the IR design and the first numbers: the author has already written that he wants a MIR for ARC elision, so the topic is his.
- Write from the start according to upstream's rules (Apache-2.0 licence header with exception, 0-based indices, `()` on calls without arguments, `'''` text blocks, tests before code), so the code can be offered without rewrites.
- If one day it becomes a contribution: every commit must be signed by a person (`Signed-off-by`), an assistant declares itself with `Assisted-by:` and not with `Co-Authored-By` (`docs/coding-assistants.adoc`).
- The three small requests that would reduce our cost the most, to be proposed as separate issues: extracting the driver from `Blaise.pas` into a unit; making `TBackendKind` open; exposing the assembler's instruction encoding.

## 8. Risks

| Risk | Effect | Countermeasure |
|---|---|---|
| The author introduces an IR of his own | Ours becomes redundant | Early Discussion (stage 2); lowering and tests remain reusable as a proof of equivalence |
| The routine boundaries are not separable in the text | The splice does not hold | Separate-object variant; decided in stage 0 |
| Implicit semantics in the backends not written in the AST | Divergences hard to find | Differential suite, bisection with `--mir-only`, comparison on the self-compilation |
| AST drift faster than our coverage | Coverage falling | `ast-coverage` guard, per-routine degradation |
| Change of the runtime ABI (string layout, vtables) | Wrong IR code | Constants read from upstream's units (`STR_LIT_HDR`, `STR_LEN_OFS`), never copied |

## 9. Outcome of stage 0 (15 December 2026)

Repository: `~/IdeaProjects/blaise-mir`, upstream as a submodule at `4b1f5ce3`. No commit made yet. Repeatable test: `./tests/check.sh --self`.

| Point to be proven | Outcome |
|---|---|
| Reduced driver that reuses upstream | Succeeded. `BlaiseMir.pas` (367 lines) produces an assembly identical to upstream's and a binary identical byte for byte, even when compiling the compiler itself (6,969,936 bytes) |
| Routine boundaries in the assembly | Recognisable: every routine closes with `.type Nome, @function`. All 4,742 of the compiler were found |
| Replacing the body of a routine | Succeeded on a routine without managed slots (`Fib` rewritten by hand, same output) |
| `Register` on the target registry | Not tested: with our own driver it is no longer needed |

Three things emerged that change the plan:

1. **The unwind table binds 3,402 routines out of 4,742 (72%).** The `blaise_unwind` section refers to labels internal to the routine (`.Lunw_s`, `.Lunw_c`, `.Lunw_e`, `.Lexit`) and to the frame offsets of the managed slots. `mir.splice` today refuses these routines. The first slice (stage 2) can stay on the 1,340 free ones, but stage 3 must begin here: either the IR emitter honours that contract (same labels, same offsets), or it also rewrites the unwind records of the replaced routine. To be decided by reading `uUnwindFacts.pas`.
2. **Upstream's link invokes the current executable as the compiler** to build the missing RTL objects. `blaise-mir` therefore redirects the call to the submodule's upstream compiler. It works, but it is a coupling to keep an eye on.
3. **The driver copies logic from `Blaise.pas`**: the classification of the link libraries (an oversight there produced a dynamic executable instead of a static one, caught by the binary comparison) and the order in which units are analysed. These are the parts that will go stale; the byte-for-byte comparison with upstream at every change of pin is the guard. Not handled yet: units as the main source, precompiled objects in the path, use cycles between implementations.

Measured cost of the splice: about 2.5 seconds more on the self-compilation (25.4 s against 22.8 s), for scanning 1.6 million lines of assembly.

## 10. Outcome of stages 1 and 2 (15 December 2026)

State in `~/IdeaProjects/blaise-mir`: 34 unit tests green (`./tests/unit.sh`), whole-program checks green (`./tests/check.sh --self`).

**Stage 1, IR.** `mir.types`, `mir.instr`, `mir.build`, `mir.print`, `mir.parse`, `mir.verify`. The verifier checks the block structure, the types, the form of every instruction and that every register is assigned before use on all paths. Compared with section 3.1 the `try` regions are still missing: they must be designed together with the unwind contract.

**Stage 2, first slice.** `mir.lower` lowers standalone routines with `Int64` and `Boolean` parameters and locals, complete control flow (`if`, `while`, `repeat`, `for`, `Exit`, `Break`, `Continue`), arithmetic without division and direct calls. `mir.emit.x86_64` generates the code without register allocation. Driver options: `--mir`, `--mir-report`, `--emit-mir`, `--mir-only`.

| Measure | Result |
|---|---|
| Test program `intmath.pas` | 9 routines out of 9 from the IR, output identical to upstream |
| Upstream compiler with `--mir` | 8 routines out of 890 from the IR; the resulting compiler compiles identically |

The exit criterion of stage 2 (Fibonacci and arithmetic loop from the IR with equal output) is met. Coverage on real code is 0.9%, as expected: it says where the work of stage 3 goes. What keeps the 882 remaining routines with upstream:

| Reason | Routines |
|---|---|
| Type of a parameter not covered (classes, `Pointer`, `Int32`, `Float64`) | 390 |
| `const`, `var`, `out` parameters or open arrays (mostly `const` strings) | 383 |
| Result type not covered | 50 |
| More than six parameters | 16 |
| Everything else (locals, `div`, `raise`, `case`, globals) | 43 |

The count concerns only standalone routines: class methods are not even candidates yet.

**Recommended order for stage 3**, from the report above:

1. Integers of every width and pointers, with `div`, `mod` and shifts (this requires reading how upstream treats division by zero, ADR-0035).
2. Class references as opaque values, field access, static and virtual method calls; at that point methods become candidates.
3. `const` and `var` parameters, global variables.
4. Strings and ARC: here the contract with the unwind table comes in (section 9, point 1), because every routine with a managed local ends up in it.
5. Records, arrays, `case`, exceptions.

Known limits of what had been written (updated in section 11):

- The generated code is slower than upstream's: every IR register lives in memory. This is intentional until stage 5.
- The two initial doubts about the `for` loop at `High(Int64)` and about the `and`/`or` operators between Booleans were closed by reading upstream's backend: the IR now mirrors its behaviour (one extra step on leaving the final test, short-circuit evaluation).

## 11. State of stage 3 (15 December 2026)

State in `~/IdeaProjects/blaise-mir` at commit `763364d`: 64 unit tests green, 16 whole-program checks green (`./tests/check.sh --self`), no upstream file modified.

| Increment | Compiler routines from the IR |
|---|---|
| Stage 2 (`Int64`, `Boolean`) | 8 out of 890 |
| Integers of every width, `div`/`mod`, shifts, `case`, `Inc`/`Dec`, `var`/`out` parameters | 67 out of 890 |
| Class references and strings with ARC, rewriting of the unwind table | 80 out of 890 |
| Methods (including constructors and destructors), fields, static and virtual calls, `inherited`, properties with getter/setter | 473 out of 3193 |
| Temporaries used as receiver released at end of statement | 477 out of 3193 |
| String literals, `Length`, equality between strings, casts between classes and pointers, `is` | 742 out of 3193 |
| Indexed properties (`Lista.Items[I]`), temporary strings in `Length` and in comparisons | 910 out of 3193 |
| Constructor calls, `Free`, `raise` | 1154 out of 3193 |
| Concatenation and runtime string functions (`Copy`, `Pos`, `SameText`, `IntToStr`, `UpperCase`, `LowerCase`, `Trim`, `Chr`, `StrToInt`) | 1546 out of 3193 |
| Arguments passed by reference | 1663 out of 3193 (52%) |
| `try`/`finally`, `try`/`except`, `raise;` (design in section 12) | 1725 out of 3193 |
| `Format` | 1957 out of 3193 |
| Parameters beyond the sixth (on the stack), `S[I]`, `X in [letterale]` | 2238 out of 3193 (70%) |
| Fields as destination (`Inc`/`Dec`, `var`/`out` arguments), comparison with the object returned by a call | 2331 out of 3193 (73%) |
| Simple records: locals, parameters, fields, copies (design in section 13) | 2381 out of 3193 (75%) |
| Record fields with managed content, reached by address | 2478 out of 3193 (78%) |
| Global variables: read, write, `Inc`/`Dec`, by reference, fields (section 14) | 2501 out of 3193 (78%) |
| `Free` on fields of other objects and on `var` parameters, call result into an unretained field, methods on `var` parameters, `SizeOf`, path and file routines | 2586 out of 3193 (81%) |
| Arrays that are fields: elements read and written with bounds checks, `Length`/`High`/`Low`, `SetLength` (section 15) | 2639 out of 3193 (83%) |
| Pointers: `PChar`, arithmetic, `P^` read and written, casts between pointers, `Inc`/`Dec`, `OrdAt` | 2688 out of 3193 (84%) |
| String constants, `PChar` of a string, casts between pointers and 64-bit integers | 2727 out of 3193 (85%) |
| `Write`/`WriteLn`, `static` members (methods and variables), `ClassName`; shared frame cells (section 16) | 2764 out of 3193 (87%) |

The denominator went from 890 to 3193 when class methods became candidates. At every increment the upstream compiler built with `--mir` recompiles itself identically, byte for byte, to the compiler built by upstream.

**How it is made.**

- *ARC.* A managed value lives in a "managed slot" of the frame (`slot $s 8 8 managed class|string`): nil on entry, released in the exit block. The retain/release rules are upstream's, verified on the assembly it generates.
- *Unwind table.* `mir.unwind` reads the `blaise_unwind` block produced by upstream and `mir.splice` rewrites it with the records of the replaced routines, so an exception that crosses an IR frame releases the same objects.
- *Temporaries.* The result of a call passed as an argument is released when the call returns; the one used as a receiver (`Crea().Metodo()`, `Crea().Campo`) lives until the end of the statement, or of the condition of a compound statement, and is released from last to first.
- *Literals and types.* The IR does not emit data yet: a string literal is the label upstream gave it in its pool, and `is` uses upstream's `typeinfo_…` symbol. If the label is not there, the routine stays with upstream.

**A defect found in upstream.** The temporaries test showed that upstream (0.17.0-SNAPSHOT, `4b1f5ce3`) evaluates incorrectly a `case` whose selector keeps a temporary alive:

```pascal
case Mk(15).N() of      { Mk creates an object, N returns 15 }
  15: WriteLn('fifteen');
else
  WriteLn('else');      { upstream prints this }
end;
```

The release of the temporary overwrites the register that holds the selector. The IR gives the right result, so the construct is outside the differential comparison. The minimal program is in `~/IdeaProjects/blaise-mir/tests/upstream-bugs/case-selector-temporary.pas`, ready if one wants to report it to the author.

**A mistake of mine, found by the self-recompilation.** When reading a field from the result of a call (`Crea().Nome`) the value was treated as an already owned reference, and therefore saved without retain. It had come in with the temporaries increment and no test program exercised it: only the compiler recompiling itself brought it out, two increments later. It is fixed and `temps.pas` now covers it. The lesson holds for the whole project: the test programs see only what they exercise, the self-recompilation is the widest net but it is not a proof of correctness.

**The cross-check on ownership.** Upstream exposes its own rule on who owns a managed value (`ArcExprOwnsRef`, in `blaise.codegen`). The lowering now queries it for every managed expression: if its answer and upstream's differ, the routine stays with upstream. It is the direct defence against the class of error described above; on the first run it immediately reported a second flag left set (harmless: it ended in a refusal).

**Other points on how it is made.**

- *Constructors.* `T.Create(Args)` allocates the instance, sets the vtable and takes the reference of the result before the constructor body starts. Meanwhile the instance sits in a managed slot: if the constructor raises an exception it is released, as in upstream.
- *Runtime strings.* Concatenation, `Copy`, `IntToStr` and the like return a string that nobody owns yet. The IR immediately takes the first reference and from there treats it as the result of a call. Upstream does retain and release at different moments but with the same effect.
- *Arguments by reference.* A variable kept in a register has no address: when a call asks for it, the routine is lowered again with that variable in a frame slot, read and written at the width of its type.

**What keeps the 862 remaining routines with upstream** (a routine counts for the first uncovered construct it meets; count at commit `Lower fields as places and comparisons with a call's object`):

| Reason | Routines |
|---|---|
| Uncovered types of parameters, locals, results (records, `Float64`, arrays, sets, interfaces, procedural types) | 225 |
| Field of a value that is not a class instance (record) | 106 |
| Global variables and typed constants | about 62 |
| Index on arrays (static, dynamic, open) | about 46 |
| `Free` on receivers other than a local or a field of `Self` | 34 |
| Field of a call's result into an unretained reference | 31 |
| Routines with nested routines | 28 |
| Other built-in functions (`SizeOf`, `SetLength`, `High`, `OrdAt`, `Length` on arrays…) | about 120 |
| The rest (class members, casts, non-integer arithmetic, single cases) | about 210 |

**Next steps of stage 3**, in the order in which they pay off most: records (fields, parameters, locals: it is the next step that requires a design, because a record is an aggregate passed and returned by address); global variables; dynamic and static arrays; `Free` and fields on the result of a call; nested routines. Stages 4 (arm64), 5 (register allocation and optimisations) and 6 (autonomy) have not started, and neither has the part of the plan on the modular front-end (section 4).

**Memory leaks.** The checks compared only the output, and a string never released prints nothing. Since 15 December 2026 `tests/heapcount.sh` counts, with gdb, the entries into the runtime's allocation and release routines, and `check.sh` compares: for every test program, the four counts between the upstream build and the IR build; with `--self`, the blocks still allocated at the end of compilation between the compiler without IR and the one with the IR routines. The first comparison found a real difference: `S := S + X` on a local, which upstream turns into `_StringAppend` (growth in place) and the IR concatenated by copying every time. It was not a leak but a quadratic cost; now the IR follows the same rule, asking upstream for it (`InPlaceAppendTail`). Two caveats on the measurement. The comparison must be made between binaries built the same way: the bootstrap compiler in `upstream/compiler/target` is not the same binary and gives different counts. And the totals depend on the working folder: when compiling a program with `uses` the compiler lists it, with three allocations (later freed) for every file present, so an output file left by one run shifts the count of the next by three. Verified by adding and removing a file: +3 and back to the previous value. Two other things shift the counts without the IR being involved: on its first run every compiler binary builds its own runtime cache (about 950 more allocations), and runtime sources taken from different paths (`--rtl-src` versus the personal configuration) move a block from one size class to another. For this reason `check.sh` runs both compilers once with the same options before counting; at that point the four counts match exactly (550210, 681, 549793, 677 on `formats.pas`). The measurement covers only the paths that the programs execute: an error branch never taken remains unverified.

**The debugger.** `opdebugger` (https://github.com/graemeg/opdebugger, by the same author as Blaise) is cloned in `~/IdeaProjects/opdebugger`, unmodified, and is built with the fixed compiler: `PATH=<blaise-mir>/upstream/compiler/target:$PATH pasbuild compile -m pdr-cli`. Its `pdr` reads the OPDF debug information that Blaise emits with `--debug-opdf`. `blaise-mir` now accepts the option: without IR routines the debug binary is upstream's byte for byte; for a replaced routine, upstream's data (statement labels, frame positions) would describe a body that is no longer there, so the lines come from the new IR instruction `line N`, which the lowering puts before every source statement and the emitter translates into a label, while the variables are removed. With `pdr` one can set breakpoints, step line by line and read the call stack through the IR routines; `print` and `locals` show nothing there. The next step is to declare the variables: every IR register has a home in memory and every slot a known offset, so the data is already there in the emitter. `pdr` does not replace gdb for counting allocations, which requires counting millions of passes without stopping.

**What following upstream costs.** The separate project requires neither fork nor patches, but it is not free: to behave exactly like upstream, `blaise-mir` mirrors internal rules that upstream does not guarantee and can change whenever it wants. They are: the moments of retain and release, the format of the unwind table, the format of the literal pool and the symbol names (`typeinfo_…`, `__sN`, the routine names), the layout of fields and vtables, the names of the runtime functions (`_StringEquals`, `_IsInstance`, `_ClassRelease`…). The risk has not been put to the test yet: the pin has never been moved from `4b1f5ce3`. The defence is `./tests/check.sh --self` after every advance of the pin: it compares the test programs with upstream and makes the compiler recompile itself, but it reports only the differences on the constructs the tests exercise. Where it can, `blaise-mir` refuses instead of guessing (label or symbol absent: the routine stays with upstream).

## 12. Design of the `try` regions (15 December 2026)

**What upstream does.** A `try` reserves 512 bytes in the frame, calls `_PushExcFrame(buf)` and then `_blaise_setjmp(buf)`: zero on normal entry, non-zero when an exception re-enters it with `longjmp`. There is no shared `finally` block: its code is copied on every exit path (end of the body, exception path, every `Exit`, `Break`, `Continue` that crosses it), always after `_PopExcFrame`. On the exception path the code takes `_CurrentException()`, pops the frame, runs the `finally` and calls `_Reraise`. For `try`/`except` the handler tries every `on` clause with `_IsInstance`; if none matches it re-raises. The semantic analyser has already done the rest before the IR sees the tree: every handler has a variable (hidden if absent) declared among the locals, and its body is wrapped in a `try`/`finally` that releases it.

**The three choices.**

1. *A dedicated terminator, not a call.* `try $slot, corpo, gestore` pushes the exception frame that lives in the slot and continues in `corpo`; as long as the frame stays pushed, an exception enters `gestore`. `_PopExcFrame`, `_CurrentException` and `_Reraise` remain normal calls. Writing `setjmp` as a call followed by a conditional jump would give the same code today, but would hide the fact that matters tomorrow: on entry to `gestore` the registers have the value they had *at the moment of the exception*, not at the end of the block that contains `try`. Today this is true for free, because every IR register lives in memory; the stage 5 allocator will have to keep in memory, inside the region, every register live on entry to a handler. The terminator is the point where it will be able to read that.
2. *The `finally` is copied, as upstream does.* The lowering keeps the stack of open `try`s; a non-local exit pops the frames from the innermost and inserts the code of the `finally`s it crosses. Same structure as upstream, hence same moments.
3. *The temporaries are released on entry to the handler.* In upstream a temporary alive during the call that raises is a "range" of the unwind table, and the runtime releases it even in the frame that handles the exception. In the IR the temporaries are slots, which the runtime does not touch in that frame (they are like the locals, which must survive). So the handler, as its first action, releases the temporary slots created inside the body of the `try`: the empty ones contain nil and the release does nothing.

**Verifier rules.** The slot of `try` exists, is not managed, measures at least 512 bytes with alignment 16; the two blocks exist. For definite assignment a register is assigned on entry to the handler only if it already was at the `try`.

**What stays out, for now.** `Exit` inside a `finally` block, and `Break`/`Continue` that leave it: on the exception path they discard the exception in flight, a case upstream treats separately. The routine stays with upstream.

## 13. Design of records (15 December 2026)

**What upstream does.** A record always travels by address. A by-value or `const` parameter arrives as a pointer and the routine immediately makes a private copy of it in its own frame (`memcpy`), even if it is `const`; `var` and `out` work on the caller's record. A local record is a block of the frame zeroed on entry (`memset`). Assignment between records is a `memcpy`. A field is the address of the record plus the offset; a field that is itself a record is an address.

**The choice: in the IR a record is its address.** No aggregate types are needed in the IR: a value of record type is a `ptr`, the space is a frame slot of the right size, the copy is a call to `memcpy`. Almost everything follows without dedicated code: reading a record variable gives its address, "loading" a record field gives the address of the field, "writing" a record copies the bytes, passing a record as an argument passes the address, and access to a field is the same computation as for an object (address plus offset). An IR with aggregates as values would only serve an optimiser that wanted to split records into registers; it is not a need of today and can be added on top.

**The perimeter: only "simple" records.** A record that contains strings, objects, interfaces or dynamic arrays is not copied with `memcpy`: every managed field must be retained and released, and the record must be cleaned up on exit and during unwind. The question "is it simple?" is passed to upstream (`ArcTypeHasManagedContent`), so the two sides cannot diverge. But the distinction concerns the *copy*, not the *access*: reading or writing a field of a record with managed content is the same address computation, and writing a string field of it follows the rules of an object field. So a record with managed content is admitted where it is only an address (field of an object, `var` parameter, argument passed to another routine) and refused where it would have to be copied or owned by the frame (local, by-value or `const` parameter, assignment of the whole record, `out` argument). Also staying with upstream are the functions that return a record (upstream passes a hidden pointer to the destination) and record methods.

**What stays out, for now.** Comparison between records; global records; elements of arrays of records; pointers to records (`P^.Campo`).

## 14. Global variables (15 December 2026)

For upstream a module variable is a fixed address, read and written with the same reference-counting rules as an object field: in the IR it is `symaddr` plus the same `LoadAt`/`StoreAt` as for fields, hence no new instruction.

**The delicate point is the name of the label.** Upstream chooses it with rules internal to its backend (bare name for the program and the runtime units, unit prefix for the others, `__pv_` if a routine has the same name, and a precedence between units that declare the same name). Copying those rules would be the kind of duplication that breaks at every move of the pin. So `blaise-mir` **does not decide**: it searches upstream's assembly for the candidate labels (bare name, `__pv_` + name, prefix of each unit + name) and proceeds only if **exactly one** exists and it is not the name of a routine. Two units with a variable of the same name give two candidates, and the routine stays with upstream.

**Out, for now:** `threadvar`, variables written with the unit qualifier, class variables, method calls on a global object (its type is not known without the symbol table), typed constants and constant strings.

## 15. Arrays (15 December 2026)

**What upstream does.** A dynamic array is a pointer to its elements (`nil` if empty), with the length in the 8 bytes that precede them; a static array is a block of fixed size. The bounds checks are of two different kinds:

- for a **dynamic** array the check is in the access code: non-null pointer and index less (unsigned) than the length, otherwise `_Raise_RangeError`;
- for a **static** array the check is placed by the semantic analyser *around the index*, as a call to an internal routine `__IndexCheck(I, Lo, Hi)` whose value is the index; a constant index is checked at compile time and generates no code.

No new instructions are needed in the IR: address of the element = base + (index − lower bound) × size, then the same `LoadAt`/`StoreAt` as for fields, so reference-counted elements (strings, objects) follow the rules of fields and record elements are an address.

**The evaluation order in a write differs by kind, and is copied.** For a dynamic array: index, first check, value, then the array is *re-read and re-checked* (computing the value may have replaced it), finally the write. For a static array: value, then index with its check.

**The perimeter.** Only arrays that are **fields** (of `Self` or of another object): there the array is not owned by the frame, so no reference counting on the array itself is needed. The index must not contain calls (upstream's order in that case has not been verified). `SetLength` passes to the runtime the routine that handles reference-counted elements, for strings and objects; other reference-counted elements are refused.

**Out, for now:** local arrays and parameters (the array's reference counting and its entry in the unwind table are needed: the `akDynArray` kind already exists in the IR), open arrays (`array of T` as a parameter, which travels as a pointer and `High` pair), global arrays, multi-dimensional arrays.

## 16. The size of the frames (15 December 2026)

**The failure.** Once the last obstacle to `TX86_64Backend.EmitExprToEax` (the recursive expression emitter, one of the longest routines of the compiler) was removed, the compiler built from the IR hit a *segmentation fault* compiling any program. The self-recompilation of `check.sh --self` found it; the routine was identified by bisection with `--mir-range` (12 rebuilds).

**The cause.** No translation error: the stack. The emitter kept every IR register in a frame cell of its own, so the frame grew with the length of the routine: for that routine **107,344 bytes per activation, against upstream's 480**. Being recursive, it exhausted the 8 MB of stack.

**The remedy: `mir.homes`.** Almost all registers are the value of one step of an expression: defined once, read further on in the same block and never again. Such a register is dead after its last use and its cell can serve the next one. The pass assigns these registers cells taken from a pool that every block starts afresh; every other register (a parameter, one assigned several times, one read in another block or before its definition in a loop) keeps a cell of its own. The cell written by an instruction is never one of those it reads. It is independent of the processor, so it will serve arm64 as it is.

**The result.** That routine drops to **7,648 bytes** per activation and the compiler from the IR recompiles itself identically.

**The measurement on the whole compiler.** Comparing the frame of every routine in the two binaries (4,889 routines with a frame, 2,705 with a different size): the sum of the frames is **561,472 bytes with the IR against 685,184 for upstream**, and the median ratio is 0.5: as a rule the IR frame is smaller, because upstream reserves space the IR does not use. The exceptions are few and large:

| Routine | IR frame | Upstream frame |
|---|---|---|
| `TX86_64Backend.EmitStmtBody` | 14,944 | 4,640 |
| `TParser.ParseStmt` | 10,416 | 8,624 |
| `TX86_64Backend.EmitExprToEax` | 7,648 | 480 |
| `TArm64Assembler.EncodeInstr` | 5,008 | 352 |

Seven routines exceed 4 KB (upstream already has some of that size), 106 exceed 1 KB.

**What remains, stated clearly.** For those few recursive routines the frame stays larger than upstream's (up to 16 times): there the recursion depth the stack can bear is lower, and a source with extreme nesting could exhaust the stack with the IR and not without it. The current checks do not measure this. The rest of those frames are the slots (one reference-counted temporary for every call result kept until end of statement, the `Format` blocks, the `try` buffers) and the registers with a cell of their own: sharing them is the first job of stage 5. It is also worth adding to `check.sh` the frame comparison done here by hand.

**The binary.** Without register allocation the code is longer: the compiler with the IR routines weighs 11.0 MB against 7.0 MB.

**A lesson on method.** `check.sh` did not rebuild `blaise-mir`: after a change to the emitter it verified the old binary. Now it always rebuilds it as the first thing.

## 17. How much of the IR's code is really executed by the checks (15 December 2026)

The percentages of section 11 count the routines **generated** by the IR, not those **verified**. The self-recompilation checks only what the compiler executes when compiling itself on Linux x86-64: the arm64 backend, the Mach-O and PE writers, the error branches never run there.

**The measurement.** `blaise-mir --mir-symbols` lists the label of every routine written by the IR; `tests/ircoverage.sh` sets a breakpoint on each with gdb and counts those reached. On the 2764 routines of the compiler:

| Check | IR routines executed |
|---|---|
| Self-recompilation (`check.sh --self`) | 1337 (48%) |
| Plus the compiler's test suite built through the IR | 2406 (87%) |
| Never executed by any check | 358 (13%) |

So with the self-recompilation alone **half of the generated routines had never been run**.

**The remedy: upstream's suites.** Upstream has 235 compiler test units (6359 tests) that link the compiler's units, and 99 of the standard library (1210 tests). `tests/suite.sh` builds the two test programs twice, with upstream and through the IR, runs them in the folder layout they expect (rebuilt with links in a temporary folder, without writing into the submodule) and demands the same report, test by test. Today they are identical: the library suite passes entirely (1210 tests, 12 ignored), the compiler suite has a single failure, the same in the two builds (a script that does not find a command here). It costs about fifteen minutes, so it is a script separate from `check.sh`.

In the compiler tests that compile and run programs, the compiler used is itself the one built through the IR.

**The limits of this test, stated clearly.**

- "Executed" does not mean "verified in every branch": it counts entry into the routine.
- The 358 never executed: 150 among driver, linker and debug, 72 of the standard library, 50 of the front-end, 33 of the x86-64 backend, 25 of arm64, 13 Mach-O, 11 of the runtime, 4 Windows. A good part is library code that is linked but that the compiler never calls (for example the classes of `Streams`); the standard library suite exercises part of it in another program, but the count above concerns only the compiler binary.
- The measurement counts the routines executed in the test process, not in the child compilers the tests launch.
- The suites were run for the first time after all the increments of stage 3: they found no differences, but until that moment half of the generated code had never run in a check.
- The library suite built through the IR takes 58 seconds against 39: the IR's code is slower today (every register lives in memory). It is a matter for stage 5.

**From here on** `suite.sh` is to be run together with `check.sh --self` at every increment, and the number to report next to the coverage is that of the routines executed, not only generated.

## 18. Reused slots (15 December 2026)

Measuring the composition of the largest frames, it turned out that they were made of slots used only once: in `EmitStmtBody` 444 temporaries, 246 `Format` blocks and 8 `try` buffers of 512 bytes. Now the lowering reuses them: a temporary becomes available again (by type, because the unwind table records the type of every slot) when whoever held it has released it; a `Format` block after the call; a `try` buffer when the whole statement has been lowered. A free slot contains `nil`, so the release done on entry to an exception handler stays correct: it concerns the slots *used* in the body of the `try`, taken from a record of uses and no longer from a range of numbers.

| Routine | Before | After | Upstream |
|---|---|---|---|
| `TX86_64Backend.EmitExprToEax` | 7,648 | 3,760 | 480 |
| `TArm64Assembler.EncodeInstr` | 5,008 | 4,832 | 352 |

Above 2 KB and more than three times upstream only these two remain; what remains is registers with a cell of their own, that is, work for register allocation (stage 5). `tests/frames.sh` does the comparison and `check.sh --self` fails if a routine exceeds 8 KB and three times upstream.

## 19. First move of the pin (16 December 2026)

The pin had been fixed at `4b1f5ce3` since the beginning. Moved to `1d36ee84` (two upstream commits, in the x86-64 backend and in the semantic analysis, 36 lines added and 13 removed in the compiler sources). Procedure: checkout in the submodule, rebuild of upstream with the previous binary and then with itself (fixed point reached), `./build.sh`, unit tests, `check.sh --self`, `suite.sh`.

**Outcome: no change needed to `blaise-mir`.** All the checks pass; the upstream suites have grown to 6369 tests and give the same report in the two builds.

It has to be read for what it is: a small move, which touched none of the rules that the lowering copies from upstream (reference counting, symbol names, field layout). It shows that the procedure works and how long it takes (about half an hour of machine time), not that a large move will be free. The real cost will be seen at the first upstream commit that changes one of those rules; the suites would now detect it.

## 20. `mir.lower.pas` split (16 December 2026)

It was at 3,649 lines against the limit of 2,000 of §4.1. It is now five units, one class per layer, each inheriting from the previous one:

| Unit | Class | Content | Lines |
|---|---|---|---|
| `mir.lower.base` | `TLowerBase` | state, types, variables, load/store with reference counting, temporaries | 805 |
| `mir.lower.calls` | `TLowerCalls` | receivers, arguments, calls, constructors, compiler routines | 715 |
| `mir.lower.expr` | `TLowerExpr` | fields, array elements, operators, strings | 872 |
| `mir.lower.stmt` | `TLowerStmt` | assignments, loops, case, try, raise | 1,060 |
| `mir.lower` | `TLowering` | routine prologue, `LowerRoutine` | 303 |

The layers call each other: the seven methods that a low layer calls in a high one (`LowerExpr`, `StringOperand`, `FieldPlace` and the like) are declared abstract in `TLowerBase`. Verification of the split: the IR of all the compiler's routines, printed before and after, is identical byte for byte.

## 21. Which total for the coverage (16 December 2026)

The percentages of section 11 are computed over all the compiler's routines, 3194 at the current pin. Among the 429 left to upstream, **59 are external declarations**: they refer to code written elsewhere and have no body. The IR will never be able to generate them, so that total is inflated.

| Total | Routines | Covered today | 90% means |
|---|---|---|---|
| All (historical series of section 11) | 3194 | 2765 (86.6%) | 2875 |
| Only those with a body | 3135 | 2765 (88.2%) | 2822 |

**Rule from here on:** both numbers are always reported. The goal of stage 3 is 90% of the routines with a body (2822), because it is the only total the IR can reach; the historical series stays alongside, so that past numbers remain comparable. Next to both goes the number of routines executed by the checks (section 17).

## 22. Dynamic arrays, resized strings, `PChar`, constant tables (16 December 2026)

**Dynamic arrays as values.** Upstream reference-counts them like strings: the block has a counter, a variable that holds it has a reference, an assignment takes a reference on the new value (except when it is the result of a call, which already arrives with its own) and releases the old one. The IR already had the `akDynArray` type reserved; it is now used: `_DynArrayAddRef`/`_DynArrayRelease`, shape 4 in the unwind table. With this, local dynamic arrays, parameters (by value, `const`, `var`), function results, assignment of the whole array and passing to a field go through the IR. A `const` parameter is borrowed and receives a place in the frame only so that it can be reached like the others.

**`SetLength` of a local string**: `_StringSetLength`, then the new string takes the place of the old one.

**`P[I]` with `P: PChar`**, for reading and writing: one byte at a raw pointer, without checks, in upstream's order (index, byte, then the pointer).

**Constant tables** (`const T: array[..] of X = (...)`): read at the label that the semantic analysis has already written in the node (`ConstArraySymbol`), without guessing it.

Test programs `dynarrays.pas` and `buffers.pas`: identical output and memory counts.

**Coverage:** 2828 routines from the IR. Over the total of routines with a body (3135) that is **90.2%**: the goal of stage 3 (2822) is passed. Over the historical total (3194) it is 88.5%.

**Not yet covered:** local static arrays, open arrays, writing elements of global arrays, `SetLength` of a string that is a field, array literals, `Copy`/`Insert`/`Delete` on arrays.

**Executed by the checks:** the self-recompilation executes 1364 of the 2828; with the compiler's test suite they are at least 2434 (86.1%), and at most 394 are never executed. "At least" because the list of routines present in the test binary used for the union is the one from the previous measurement: the routines that moved to the IR in this increment count only if the self-recompilation executes them. `suite.sh --coverage` now also saves that list (`target/suite.syms`), so the next union is exact.

## 23. Stage 5, first step: values in machine registers (16 December 2026)

**Order of the stages.** By the user's decision stage 5 comes before stage 4 (arm64): this machine is Linux x86-64, an arm64 emitter could not be run on it and would be more code generated but not verified.

**The starting point.** Every IR register lived in a frame cell: every instruction loaded its operands from memory and wrote the result back there. `mir.homes` already assigned the cells without overlaps (one of its own for each variable, a shared pool for the values of a single block).

**The step.** The most used cells, up to five, live in a machine register instead of in the frame: `rbx`, `r12`, `r13`, `r14`, `r15`, the ones a call preserves, so there is nothing to save around calls. Use is counted per instruction and weighted eight times for each loop level (a backward jump closes a loop over the blocks it jumps across). The prologue saves the registers used into the frame, every `ret` restores them. It is not yet a linear-scan allocation: a promoted cell keeps its register for the whole routine.

**Exceptions.** Upstream's exception buffer saves all those registers, and upstream itself keeps variables in `r14`/`r15` with the rule "no promotion in routines with a `try`": a variable written inside the `try` and read in the handler would be stale after the exception returns. Here the rule is the same for variables; in a routine with a `try` only the cells of the shared pool are promoted, whose values do not leave the block.

**Measurement** (self-compilation of the compiler, CPU time, minimum of three):

| Compiler | Time | Size |
|---|---|---|
| Upstream | 21.39 s | 7.0 MB |
| IR, everything in the frame (`--mir-no-registers`) | 24.20 s (+13%) | 11.0 MB |
| IR with registers | 21.65 s (+1.2%) | 9.2 MB |

**What this measurement does not say.** The compiler is a workload made of calls and memory, where the generated code weighs little: the starting 13% was already small. On tight arithmetic code (recursive Fibonacci plus a loop of multiplications and shifts, CPU time) the distance is larger: upstream 0.57 s, IR with registers 0.75 s (+32%), IR everything in the frame 1.06 s (+86%), gcc `-O2` 0.41 s. The comparison with FPC `-O2` was not made. The exit criterion of the stage ("fewer calls to `_StringRelease`", "Fibonacci below FPC `-O2`") remains far away: what is needed is instruction selection with direct operands, then SSA and the cancellation of retain/release pairs.

`--mir-no-registers` stays as an aid for isolating an error in the promotion.

## 24. Front-end: `uSemantic.pas` split by a program (16 December 2026)

This is the map of §4.2, written as a re-runnable tool: `tools/split-class.py` reads upstream's `uSemantic.pas` at the current pin and a table of rules (`tools/split-semantic.rules`: "layer, regular expression on the method name"), and writes the same lines of code into `target/split` as sixteen units. Upstream is not touched and no method body is rewritten.

**Shape chosen.** Not the "collaborating classes with a shared context" hypothesised in §4.2, but the technique tried the same day on `mir.lower`: a **chain of classes**, one per unit. The core (`uSemantic.core`) holds the 212 fields, the routines that are not methods and the methods that no rule names; each layer inherits from the previous one; at the top `uSemantic.pas` declares `TSemanticAnalyser` as the last link, so the rest of the compiler does not change. A method that a low layer calls in a high one is declared in the core `virtual; abstract` and overridden where it lives. It is the shape that does not require rewriting the bodies; real collaborators would require changing every access to a field.

**Result at pin `1d36ee84`** (30,192 lines, 449 methods):

| Unit | Lines | Methods |
|---|---|---|
| `uSemantic.core` | 5,811 | 132 |
| `uSemantic.facts` | 532 | 23 |
| `uSemantic.scope` | 1,324 | 29 |
| `uSemantic.access` | 262 | 11 |
| `uSemantic.types` | 1,652 | 34 |
| `uSemantic.consts` | 968 | 17 |
| `uSemantic.checks` | 1,434 | 38 |
| `uSemantic.xref` | 370 | 11 |
| `uSemantic.generics` | 2,533 | 30 |
| `uSemantic.overloads` | 703 | 11 |
| `uSemantic.closures` | 1,670 | 19 |
| `uSemantic.rewrite` | 818 | 12 |
| `uSemantic.stmts` | 3,300 | 15 |
| `uSemantic.exprs` | 5,272 | 38 |
| `uSemantic.decls` | 3,511 | 29 |
| `uSemantic` | 49 | 0 |

**The proof that behaviour does not change** (`tools/split-frontend.sh`), which is upstream's own:

1. the compiler built from the split units compiles the unsplit sources into the **same bytes** as the upstream compiler;
2. with `--suite`, the upstream tests built on the split units and run next to the split compiler give the **same report**: 6369 tests, the same single failure due to the environment.

Self-compilation time: 21.13 s against 21.29 s for upstream, that is, no measurable difference, even though 123 calls have become virtual.

**What it measures, and what it does not solve.**

- **The entanglement is high: 123 methods out of 449 are called from low to high.** The split into files is mechanical, the split into independent components is not: all the layers see all the fields and call back into each other. This number is the measurement that §4.2 wanted.
- **The large files stay large where the methods are large**: `AnalyseTypeDecls` is 1,306 lines, `AnalyseFuncCallExpr` 1,205. Splitting the methods is a code change, not a move, and it is up to the author.
- The core still has 132 methods with heterogeneous names, which the table does not classify.
- The layer names and the table are my proposal, not a structure agreed with the author.
- The split units compile only with the upstream compiler (the layers use `uSemantic` in the implementation section, a cycle that `blaise-mir` does not handle).
- Nothing has been proposed to upstream. `CONTRIBUTING` asks for a discussion before code and for requests under 1,500 lines: this material serves to open that discussion with real numbers, not to be sent as it is.

**Following upstream.** The tool is not a patch: at every move of the pin it is re-run. A new method that no rule names ends up in the core without breaking anything; a `forward` declaration among the free routines, of which there are none today, would make it stop with a message.

## 25. The routines never executed: targeted workloads (16 December 2026)

The exact list, at the coverage of 2828 routines, said **375 never executed** by the self-recompilation and the compiler's suite. Three new tests reduce them to **197 (7.0%)**:

| Test | Never executed afterwards |
|---|---|
| Self-recompilation and the compiler's test suite | 375 |
| `tests/workloads.sh`: 33 runs of the compiler with the IR routines in modes that the self-recompilation does not touch | 308 |
| Standard library suite (another program, the same routines) | 269 |
| `tests/programs/libtour.pas`: calls the library routines that no suite calls | 197 |

**`workloads.sh`** runs the upstream compiler and the one with the IR routines with the same arguments and demands the same result: every file written, the two streams, the exit code. The workloads: the other five targets (assembly and binary), cold and warm incremental compilation, `--static`, `--dynamic`, `--debug`, `--debug-opdf`, `--dump-ast`, `--check`, `--emit-xref`, `--emit-tokens`, `--emit-iface`, `--warn-narrowing`, external assembler and linker, sources with syntax and semantic errors, missing source, the whole compiler emitted for macOS arm64. All identical; 8 end in an error, the same one in the two compilers.

Two differences encountered and explained, neither one an error of the IR:

- with external assembler and linker the binary changes from one run to the next even with the upstream compiler alone: there, what the produced program prints is compared;
- the `.bif` files record a fingerprint of the compiler binary, which is necessarily different: it is neutralised in the comparison.

**The 197 that remain:** 52 driver, linker, units, 35 other, 30 front-end, 30 x86-64 backend/assembler, 22 arm64, 19 library, 9 Mach-O. They are rare paths of the compiler; an error there would stay invisible.

**How to read the 93%.** It counts entry into the routine, not its branches. For library routines "executed" means executed in another program (the library suite or `libtour`), with the same body generated from the IR, not inside the compiler, where they are code that is linked but never called.

## 26. Stage 5, second step: instruction selection (16 December 2026)

Four things in the x86-64 emitter, none in the IR:

- **direct operands:** the second operand of an operation or of a comparison stays where it is when it is a 32-bit constant or a value in a machine register (`addq $3, %rax`, `cmpq %r12, %rax`, `shrq $3, %rax`, `imulq $31, %rax, %rax`);
- **rax remembered:** the emitter knows which IR register `rax` contains and does not reload it; every instruction outside an explicit list, and every start of a block, clears the memory;
- **comparison and jump fused:** a comparison read only by the jump that follows it decides with the flags, without building the boolean value;
- **no jump to the next block.**

| Measurement | upstream | IR before | IR now |
|---|---|---|---|
| Self-compilation, CPU, minimum of 3 (RTL cache cold) | 24.74 s | 25.66 s | 23.05 s |
| Arithmetic benchmark | 0.58 s | 0.78 s | 0.62 s |
| Compiler binary | 6.97 MB | 9.21 MB | 7.66 MB |

The self-compilation times in this table are not comparable with those of section 23: here the RTL cache is deleted before every measurement.

Checks: `unit.sh` 77 tests; `check.sh --self` (identical rebuild, equal heap counts, frames); `suite.sh` (1210 and 6369 tests, same report); `workloads.sh` (33 identical runs).

## 27. Stage 5, third step: transient registers, in-place forms, literals (16 December 2026)

- **Transient registers** (`mir.homes`): a register read only once, by the instruction immediately after the one that defines it and as the first operand, receives no home at all: it stays in the working register. If the emitter no longer finds it there, it refuses the routine, which remains upstream's: none has been refused (2828 before and after).
- **In-place forms** (emitter): memory operand (`addq -24(%rbp), %rax`), commutative operands swapped when the second one is at hand, copy in a single move, comparison where the value lives, in-place update (`I := I + 1` becomes `addq $1, %rbx`).
- **Promotion threshold** lowered: a home used twice goes into a machine register.
- **Literals** (`mir.arc`): removed the retains and releases whose operand is, in the same block, a string literal, which is immortal.

Tried and discarded: the nil test before every release removes calls but not time, and makes the binary grow by 3%.

| Measurement | upstream | IR after §26 | IR now |
|---|---|---|---|
| Self-compilation, CPU, minimum of 3 | 24.39 s | 23.11 s | 22.62 s |
| Compiler binary | 6.97 MB | 7.66 MB | 6.81 MB |
| Frames of all the routines | 1,290,896 bytes | 1,038,608 | 1,020,992 |
| Arithmetic benchmark | 0.59 s | 0.62 s | 0.62 s |
| Recursive Fibonacci(42) | 1.22 s | 1.50 s | 1.30 s |
| Calls to `_StringRelease` while compiling `dynarrays.pas` | 2,084,616 | 1,972,582 | 1,972,582 |
| Calls to `_StringAddRef`, same compilation | 1,404,966 | 1,292,929 | 1,241,634 |

**Exit criteria of stage 5, as things stand.**

- *Fewer calls to `_StringRelease`*: yes, but only slightly (−5.4% the releases, −11.6% the retains), counted with gdb on a small compilation, not on the self-compilation. The difference on the releases comes from the lowering, not from an analysis: the cancellation of actual pairs is not there. In the compiler's IR there is not a single retain/release pair on the same value without a call in between: facts about ownership across calls are needed.
- *Fibonacci below FPC `-O2`*: **no**. FPC 3.2 `-O2` takes 0.96 s, upstream 1.22 s, the IR 1.30 s. The IR's code for `Fib` has fewer instructions than upstream's but is not faster; without a profiler on the machine (`perf` is missing) I cannot say why. The arithmetic loop is by now shorter than upstream's (9 instructions in the body) and takes the same time: it is dominated by the dependency chain of the multiplication.

**Not done in stage 5:** SSA, elimination of bounds checks, real linear scan. The current promotion chooses up to five homes by weight; the homes are already shared between registers that are not live together, so the gain expected from a linear scan is in the cases with more than five hot homes.

Checks: `unit.sh` 78 tests; `check.sh --self`; `suite.sh` (1210 and 6369 tests, same report); `workloads.sh` (33 identical runs).

## 28. Front-end: the parser too, and the order of the layers (16 December 2026)

The tool of section 24 is no longer tied to `uSemantic.pas`: `tools/split-class.py UNIT CLASS PREFIX RULES OUTPUT` splits any unit made of a single class. `tools/split-frontend.sh` (formerly `split-semantic.sh`) applies it to the two monolithic units of the front-end and proves the result together.

| Unit | Lines | Methods | Units generated | Methods called from a lower layer |
|---|---|---|---|---|
| `uSemantic.pas` | 30,192 | 449 | 16 | 93 (were 123) |
| `uParser.pas` | 7,883 | 127 | 10 | 13 (were 17) |

**The parser is much less entangled than the semantic analysis**: 10% of the methods are called from below, against 21%. The layers are tokens, names, refusals, constants, types, expressions, statements, declarations; the largest of the units has 2,450 lines.

**The order of the layers is now computed.** `--suggest-order` searches, moving one layer at a time as long as it improves, for the order of the chain with the fewest methods called from below. The rules fix it with an `@order` line, separate from the order of the lines (which only decides which rule a name meets first). It is a local search: it finds a better order, it does not prove that it is the best.

Proof, with both units split: same bytes in the self-compilation, and the 6369 upstream tests give the same report (1 failure, the same one).

The limits of section 24 remain: it is a split into files, all the layers see all the fields, the bodies are not touched. The 93 methods of the semantic analysis are the list from which a real split into components would start.

## 29. Stage 3 beyond 90%: from 2828 to 2952 routines (16 December 2026)

| Step | Routines from the IR | Out of 3135 with a body | Out of 3194 |
|---|---|---|---|
| Start of the day | 2828 | 90.2% | 88.5% |
| Globals as receivers, `High`/`Low`, cast to object, external routines | 2905 | 92.7% | 91.0% |
| `Free` of the result of a call, `@` operator | 2925 | 93.3% | 91.6% |
| Calls to nested routines | 2952 | 94.2% | 92.4% |
| Predefined routines that are a call to the runtime | 2981 | 95.1% | 93.3% |
| Record-typed results without reference-counted fields | 2994 | 95.5% | 93.7% |

The 90% is now passed on both totals of section 21.

**What was added, and how it was decided.** Each form was written by reading what upstream's backend does for that form, not by analogy:

- **Method or `Free` on a global variable that holds an object:** the receiver is read from the global, borrowed like a field; `Free` releases and zeroes the global.
- **`High` and `Low` of an ordinal type:** constants, with the same table as upstream (including subranges and enumerations with explicit ordinals).
- **Cast of a 64-bit integer to a class reference** (`TObject(1)` used as a tag in lists).
- **Calls to `external` routines:** on this target they are called like the others, with the name they are bound to. Still refused are those with a variable number of arguments, with a record by value (it would travel according to the C convention) or with a reference-counted result (nobody declares its ownership). It was the most numerous category: 66 routines.
- **`Free` of the result of a call or of a getter:** no variable to zero, the reference received is released.
- **`@X`:** address of a local, of a `var` parameter, of a global, of a field, of a dynamic array element (with the bounds check, like upstream). Simple values only: the address of something reference-counted would allow writes that bypass the counting.
- **Nested routines:** the outer routine passes to the nested ones, before the arguments, the addresses of the variables they use, in the order the front-end has computed; a variable kept in a register is moved into the frame with the same mechanism as `var` parameters. The bodies of the nested routines remain upstream's: in the list of routines they do not appear as entries of their own.

- **Predefined routines:** `GetMem`, `ReallocMem`, `FreeMem`, `ZeroMem`, `CompareStr`, `CompareText`, `Abs` on integers, `UpCase`, `ParamStr`, `GetCurrentDir`, `FileAge`, `ChangeFileExt`, `ListDir`, `DeleteFile`, `WriteFile`, `AppendFile`, `Halt`. The strings that the runtime returns are born without an owner, as for upstream (`ArcExprIsUnownedStrTransient`). Two peculiarities of upstream are kept: `Abs` on a `UInt32` reads it as signed (that case is refused) and `UpCase` does not release a string created as an argument (this too is refused).
- **Record-typed results without reference-counted fields:** with upstream's classification (`RecretClassify`, called directly). An 8-byte record comes back in the result register; a larger one in a buffer of the caller, whose address precedes `Self` and the arguments. In `V := F(...)` the call writes `V` directly, zeroed before evaluating the arguments, only if no argument can read it: the predicate is upstream's (`CallAliasesDestVar`: every argument that is not a literal or the name of another variable counts as a possible read). In the other cases the result arrives in a block of the frame and is copied. Still refused are the two-register and floating-point classes, which do not appear in the compiler.

**New test programs**, all in the `check.sh` cycle (output and heap counts equal to upstream): `globals2`, `externals`, `frees2`, `addresses`, `nested`, `builtins2`, `recresults`.

**What remains (200 routines, of which 59 without a body):** record-typed results with reference-counted fields (27), records by value with reference-counted fields (25) and local records with reference-counted fields (7), which have the same prerequisite (field-by-field copy and release, and a new shape in the unwind table); floating point (about 20); local static arrays; procedure-typed parameters; interfaces as values.

## 30. Records with reference-counted fields: from 2994 to 3049 routines (16 December 2026)

It was the prerequisite common to three categories of refusals: record-typed results with reference-counted fields (27 routines), parameters by value (25), locals (7).

**Design.** Upstream describes a frame record in the unwind table with an entry of kind "aggregate" that points to a release routine generated for that type. Here it is not needed: a frame record is described **field by field**, every string, object or dynamic array as a normal entry at the offset where it is located. The runtime releases the same things, and there is nothing to add to upstream's table of pointers. In the IR a slot can declare `fields string 0 class 8`; the emitter zeroes those words in the prologue and writes the entries, the verifier checks that they fit in the slot.

**Rules, read from upstream's assembly and reproduced:**

- **Local:** zeroed on entry; on exit every field is released, in field order.
- **Parameter by value:** the routine works on a copy; after the copy it takes one more reference to every field and releases them on exit. A `const` parameter is the caller's record, borrowed.
- **Whole copy `A := B`:** one more reference to what `B` holds, one fewer to what `A` held, then the bytes.
- **Result:** always in the caller's buffer, which remains its owner (the called routine does not declare it in its own table). In `V := F(...)` without arguments that could read `V`, the caller releases the fields of `V`, zeroes it and passes its address. Otherwise, and when the destination is a field, the result arrives in a block of the frame and its bytes, references included, pass to the destination.
- **Result used as a value** (`Join(Make(a, b))`, `Make(a, b).Name`): a block of the frame that the statement releases and zeroes when it finishes; the routine does so on exit for the statements interrupted by an exception handled elsewhere.

**An upstream defect, left to upstream.** A `Break`, `Continue`, `Exit` or `raise` that leaves a statement which still holds a record returned by a call (typically in the condition of an `if`) never releases it: upstream leaks a block at every pass. Measured with `heapcount.sh` on four minimal programs. Reproducing the leak would make no sense and behaving better would violate the rule of identical behaviour, so those routines remain upstream's (`Skips` in `mrecords.pas` documents it: it leaks a block in both builds). It is a candidate for a report to upstream.

**Not covered:** nested records or fixed-size arrays with reference-counted content, interface, weak or closure fields.

**Verification:** `mrecords.pas` (locals, parameters, copies, results in variables, fields, globals and `var` parameters, exceptions across frames, use as a value in loops) with output and heap counts equal to upstream; two unit tests on record slots.

## 31. Casts, `is`, `Free` and bytes through a pointer: from 3049 to 3072 routines (16 December 2026)

Four small refusals, each resolved by reading what upstream does:

- **Cast of an object returned by a call** (`TFoo(Lista.Get(I))`): it is the same object with the reference that the call delivered, but upstream sees it that way only when the cast is written with the name of the class itself (`ArcExprOwnsRef`); with another name it never releases it, and that case remains refused.
- **`is` on an object returned by a call:** the reference is released after the test, as upstream does.
- **`Free` on an element of a dynamic array of objects** (release and zeroing at the address of the element, with the index check) **and on the result of an indexed property** (the reference delivered by the getter).
- **`P[K] := Chr(N)` and `P[K] := 'x'` through `PChar`:** the byte is written directly, without creating a string.

Test program: `casts2.pas`.

| | Routines from the IR | Out of 3135 with a body | Out of 3194 |
|---|---|---|---|
| After the records with reference-counted fields | 3049 | 97.3% | 95.5% |
| After this section | 3072 | 98.0% | 96.2% |

**What remains (122 routines, of which 59 without a body):** floating point (about 15), procedure-typed parameters and locals (about 15), pointers to reference-counted values (11), interfaces (5), open arrays (5), `for in` (2), plus single cases.

## 32. Stage 5, fourth step: liveness analysis, registers that a call does not preserve, fast exit (16 December 2026)

New unit `mir.live`: for the registers that are not local to a block (parameters, variables, values that leave the block; up to 64 per routine, one bit each) it computes with the backward equations which ones are live where. A routine with a `try` is left as it was: the exception paths are not in the block terminators.

Four things rest on this analysis:

- **Dead copies** (`MirDropDeadCopies`): the copy into a register that no path reads before rewriting it is removed. It is the zero with which `Result` and the variables start when every path assigns them.
- **Registers that a call does not preserve** (`mir.homes`): a home that does not hold a value across a call lives in `r10` or `r11`, with nothing to save and restore. The shared homes of the values of a single block are now two groups, those that cross a call and those that do not.
- **`lea`** (emitter): machine register plus or minus a constant in a single instruction; if the result is read only by the next instruction, it is computed directly where that one wants it (the register of an argument, the home of a variable).
- **Fast exit without a frame** (emitter): if the routine begins by comparing an argument with an argument or a constant and, on one side, returns an argument or a constant passing only through copies and jumps, that side is emitted before the prologue: comparison, jump, value, `ret`. The rest of the routine follows whole. It is not applied when the lines for the debugger are generated. In the compiler **21 routines** take it: it is a rare form, and it must be said that I looked for it while looking at Fibonacci.

| Measurement | upstream | IR at §27 | IR now |
|---|---|---|---|
| Self-compilation, CPU, minimum of 3 | 22.50 s | 22.62 s | 18.72 s |
| Compiler binary | 6.97 MB | 6.81 MB | 6.71 MB |
| Frames of all the routines | 1,275,424 bytes | 1,020,992 | 972,272 |
| Arithmetic benchmark | 0.58 s | 0.62 s | 0.56 s |
| Recursive Fibonacci(42) | 1.23 s | 1.30 s | 0.89 s |

The columns are not entirely comparable: between §27 and now another 244 routines have moved to the IR (2828 → 3072), and the machine today measures upstream at 22.5 s where back then it measured 24.4. The clean comparison is between today's two columns: **−17% of time in the self-compilation** compared with upstream.

**Exit criteria of stage 5.**

- *Fibonacci below FPC `-O2`*: **yes, narrowly**: 0.89 s against 0.96 s (FPC 3.2). The margin comes almost entirely from the fast exit: half of Fibonacci's calls are base cases.
- *Fewer calls to `_StringRelease`*: unchanged since §27 (−5.4%), there has been no work on this.

**Still not done in stage 5:** SSA, elimination of bounds checks, cancellation of retain/release pairs across calls, real linear scan.

Checks: `unit.sh` 83 tests (three new: registers across a call, dead copy, fast exit); `check.sh --self` (36 programs, identical self-recompilation, 3072 routines); `suite.sh` (1210 and 6369 tests, same report); `workloads.sh` (33 identical runs).

## 33. Correction: the total "3135 routines with a body" was wrong (16 December 2026)

Section 21 said that 59 of the routines left to upstream were external declarations without a body, and from there on I reported two totals, 3194 and 3135. **It is false, and the error is mine.** The driver skips the declarations without a body before counting them (`if ADecl.Body = nil then Exit`): all the 3194 routines counted have a body. The 59 were routines with a body refused with the message «external routine X», where X is the external routine they *called*; I read the name after the colon as if it were the refused routine. Verified today: no `external` declaration appears in the report, neither among the covered ones nor among the remaining ones, and since section 29 those calls go through the IR.

Consequences:

- **There is only one total: 3194.** The percentages "out of 3135" in sections 21, 22, 29, 30 and 31 are inflated by about two points. The "Out of 3194" rows of the same tables are right.
- **The goal of stage 3 (90%) is 2875 routines, not 2822.** Section 22 gave it as reached at 2828 (which is 88.5%): it was not. It was actually reached in section 29, at 2925.
- The phrases "of which 59 without a body" in sections 29 and 31 are to be read without that aside: the remaining routines all had a body, so the IR could get to cover them. The same holds for the message of commit `3d902dd`, which reports "98.0% of the 3135 with a body": the right number is 96.2% of 3194.

| Section | Routines from the IR | Declared percentage (out of 3135) | True percentage (out of 3194) |
|---|---|---|---|
| 22 | 2828 | 90.2% | 88.5% |
| 29 | 2994 | 95.5% | 93.7% |
| 30 | 3049 | 97.3% | 95.5% |
| 31 | 3072 | 98.0% | 96.2% |

## 34. Procedure-typed values and pointers to reference-counted values: from 3072 to 3102 routines (16 December 2026)

- **Address of a routine** (`TCompare = function(...)`): parameters, locals and module variables of this type are a pointer; the call through the variable evaluates the arguments like a direct call and reads the address afterwards, like upstream; `@Routine` is the symbol; the cast between pointer and procedure type is the same word.
- **Method pointer** (`procedure(...) of object`): two words, address and object. The parameter arrives as the address of the caller's block and the routine makes a copy of it; `@Oggetto.Metodo` builds the block in the frame (from the vtable if the method is virtual), with the object borrowed; the call takes a reference to the object after the arguments and releases it on return, like upstream. Still refused: local and module variables of this type, parameters beyond the sixth register, `reference to`.
- **Strings, objects and arrays through a typed pointer** (`S^` with `S: ^string`): the read is borrowed, the write is that of a field (the place takes a reference, unless the value is already owned, and releases the one it had). This way the internals of `TStringList` go through the IR.
- **Property writes and calls rewritten by the semantic analysis**: where upstream emits the call that the semantic analysis has put in place of the statement (`LoweredSetterCall`, `LoweredCallStmt`), the lowering does the same.

Test programs: `procvals.pas`, `ptrmanaged.pas`.

| | Routines from the IR | Out of 3194 |
|---|---|---|
| After section 31 | 3072 | 96.2% |
| After this section | 3102 | 97.1% |

**What remains (92 routines, all with a body):** floating point (15), built-ins not yet covered (about 12), interfaces (8), local static arrays (5), open arrays (5), `SetLength` of arrays of records (5), array index that can call (5), per-thread variables (5), `weak` fields (3), and single cases.

Checks: `unit.sh` 83 tests; `check.sh --self` (38 programs, identical self-recompilation); `suite.sh` (1210 and 6369 tests, same report); `workloads.sh` (33 identical runs).

## 35. Remaining built-ins, ordering between strings, local static arrays: from 3102 to 3117 routines (16 December 2026)

- **Built-ins**: `ProcessCreate`, `ProcessSetExe`, `ProcessAddArg`, `ProcessExecute`, `ProcessWaitOnExit`, `ProcessFree`, `ProcessRunning`, `ProcessExitCode`, `ProcessReadOutput`, `ParamCount`, `RenameFile`, `ForceDirectories`, `Assigned` (on a value not returned by a call), `string(PChar)`.
- **Ordering between strings** (`<`, `>`, `<=`, `>=`): `_StringCompare` and the comparison with zero of its 32-bit result, like upstream.
- **Built-in function used as a statement** (`ForceDirectories(...)` without using the result), when the result is not a reference-counted value.
- **Local static arrays of simple values** (`Buf: array[0..19] of Byte`): a block of the frame zeroed on entry, like upstream; read, write and `@Buf[I]` with the bounds check that the semantic analysis has already inserted. Still refused are local static arrays of strings, objects or records.

Test programs: `builtins3.pas`, `localarrays.pas`.

| | Routines from the IR | Out of 3194 |
|---|---|---|
| After section 34 | 3102 | 97.1% |
| After this section | 3117 | 97.6% |

Checks: `unit.sh` 83 tests; `check.sh --self` (40 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (1210 and 6369 tests, same report); `workloads.sh` (33 identical runs).

## 36. Weak fields, arrays of records, per-thread variables, "quiet" indices: from 3117 to 3133 routines (16 December 2026)

- **`[weak]` fields**: the read is that of a normal field (upstream generates the same code); the write goes through `_WeakAssign`, which registers the place without taking a reference; a value returned by a call is released afterwards, like upstream.
- **`SetLength` on arrays of records with reference-counted fields**: it needs the `__DynElems_<n>` routine that upstream generates for that type. The number depends on the internal order of its backend, so it cannot be computed: the environment reads it from the body that upstream produced for the same routine, and answers only if there is exactly one.
- **Per-thread variables** (`threadvar`) of simple values: new IR instruction `tlsaddr @Simbolo`, emitted as `movq %fs:0` plus `leaq Simbolo@tpoff`. Those that contain reference-counted values stay with upstream (it "arms" them for the end of the thread). The splicer now distinguishes the labels in `.tbss`/`.tdata`: a per-thread variable is never again mistaken for a global.
- **Index that upstream considers "with a call"** but that cannot modify the array (`Length`, `Ord`, `High`, `Low`, `SizeOf`, conversions between integers, check of another index): upstream reads the array before the index and the IR after, a difference observable only if the index replaced the array.
- **Write of an element of a module array.**

Test programs: `weakrec.pas`, `quietindex.pas`, `threadvars.pas` (with two threads). Unit tests: 85.

| | Routines from the IR | Out of 3194 |
|---|---|---|
| After section 35 | 3117 | 97.6% |
| After this section | 3133 | 98.1% |

**61 routines remain**: floating point (16), interfaces (8), open arrays (5), closures (3), and single cases.

Checks: `unit.sh` 85 tests; `check.sh --self` (43 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (1210 and 6369 tests, same report); `workloads.sh` (33 identical runs).

## 37. 64-bit floating point: from 3133 to 3141 routines (16 December 2026)

**Design choice.** A `Float64` lives where an integer would live, as a sequence of bits: in a general register or in a frame cell. It passes through `%xmm0`/`%xmm1` only for the duration of an operation, and through the `%xmm` registers of the convention when it is an argument or a result. This way the liveness analysis, the register assignment and the copies remain those of the integers, without a second class of registers. It costs one more `movq` per operand; the compiler uses floats very little, so here what counts is coverage, not speed.

**IR.** Two new instructions: `fconst f64 <text>` (the number as the assembler reads it: upstream passes the text of the literal to `.double`, and the same text gives the same bits) and `fpround` (rounding to nearest, ties to even, `cvtsd2si`; `fptosi` truncates). `fadd`/`fsub`/`fmul`/`fdiv`, `fcmp`, `sitofp` were already in the IR but the emitter did not know them.

**Same as upstream, verified by reading its code:**

- comparisons according to IEEE 754: with a NaN everything is false except `<>`; `<` and `<=` are asked as `>` and `>=` with the sides swapped, `=` also requires the parity flag to be clear;
- negation by flipping the sign bit (hence `-0.0` and the sign of a NaN), not with `0 - x`;
- an integer where a float is needed is converted with `cvtsi2sdq`; an integer literal is the number `N.0`;
- `mod` between floats is `_BlaiseFMod`; `Trunc` truncates, `Round` uses the processor's rounding mode;
- arguments: each kind counts its own registers (integers `%rdi`…, floats `%xmm0`…).

**Not covered, stays with upstream:** `Float32`; floats passed on the stack (more than 8, or with more than 6 integers); `Abs`, `Sqrt` and the other mathematical built-ins; `Format` and `Write` with floats; conversion from 32- and 64-bit unsigned integers.

Test program: `floats.pas` (exact bits of the results, NaN, infinity, `-0.0`, eight floats and six integers in the same call, fields, records, arrays). Unit tests: 88.

| | Routines from the IR | Out of 3194 |
|---|---|---|
| After section 36 | 3133 | 98.1% |
| After this section | 3141 | 98.3% |

**An unstable test fixed.** `builtins3.pas` read the output of a child process while it was running: the pieces read, and therefore the blocks allocated, depended on timing (once 41 against 40, in the *upstream* build). Now it waits for the child to end and then reads: 40 runs out of 40 equal.

Checks: `unit.sh` 88 tests; `check.sh --self` (44 programs, identical self-recompilation); `suite.sh` (1210 and 6369 tests, same report: the standard library exercises floats in formatting and in math); `workloads.sh` (33 identical runs).

## 38. Retain and release of `nil` without a call (16 December 2026)

The runtime routines (`_StringRelease`, `_ClassRelease`, `_StringAddRef`…) return immediately when they receive `nil`. The emitter now does that check in place (`testq %rdi, %rdi` / `je` past the call) when the operand is an IR register: the behaviour is the same, the empty call is not made. No additional routine from the IR: they remain 3141 out of 3194 (98.3%).

**Measurement** (the compiler built from the IR compiling `dynarrays.pas`, calls counted with a gdb breakpoint):

| Runtime routine | Before | After |
|---|---|---|
| `_StringRelease` | 2,161,092 | 1,579,853 (−27%) |
| `_ClassRelease` | 5,944,533 | 5,508,678 (−7%) |
| `_ClassAddRef` | 2,950,117 | 2,943,816 |

The self-compilation time **does not change measurably** (17.4 s before, between 17.2 and 18.6 s after, three runs each): the call saved was already an immediate return. The output of the self-compilation is identical byte for byte.

**Cancellation of retain/release pairs: it does not pay.** On the IR of the whole compiler (15,329 retains, 28,608 releases) the pairs on the same register in the same block are 32, all with a call in between. The retains almost always follow a call (10,265) or a read (2,988); the releases follow a read (28,247). To remove any of them an ownership analysis between blocks and across calls would be needed, not a local cleanup.

**A false alarm to remember.** Under gdb 18.1 the compiler (two threads) went into `SIGSEGV` at random with a breakpoint on `_ClassRelease` or `_ClassAddRef`, also in the build preceding this change and once in upstream's; outside gdb, 60 runs out of 60 correct. With `set displaced-stepping off` it no longer happens: it is the debugger, not the generated code.

Unit tests: 89 (`TestReleaseOfNilMakesNoCall`).

Checks: `unit.sh` 89 tests; `check.sh --self` (44 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (1210 and 6369 tests, same report); `workloads.sh` (33 identical runs).

## 39. More built-ins: from 3141 to 3145 routines (16 December 2026)

- `GetProcessID`: call to `_GetProcessID`, 32-bit result extended, like `ParamCount`.
- `Abs` of a `Float64`: `_BlaiseFabs`, like upstream (`Abs` on integers was already there).
- `StrToDouble`: `_StrToDouble` with the result in `%xmm0`; a string built for the call is released afterwards, like upstream.
- `RemoveDir`: `_RemoveDir`, same form as `DeleteFile`.

Routines recovered: `TryStrToFloat`, `ConstFloatMod`, `BinDirCacheWritable`, `TBackendDriver.EnsureRTLObjects`.

Test program: `builtins4.pas` (same output and same blocks allocated and freed: 431 and 429 in both builds).

| | Routines from the IR | Out of 3194 |
|---|---|---|
| After section 37 | 3141 | 98.3% |
| After this section | 3145 | 98.5% |

**49 routines remain**, almost all single cases. The groups: array index that really calls (4), interfaces `ICodeGen`/`IContainerWriter`/`IReaderFrom` (8), open arrays (5), address of something that is not a simple variable (3), `Format` with float arguments (2), `for … in` (2), `Float32` (2), closures (3), `UpCase` of the result of a call (2, where upstream leaks a reference: it stays with upstream on purpose). Not understood: `Pointer(Sentinel)` in `_LeakTrackerEnable` is refused, while the same form in a test program goes through.

Open arrays touch some forty points of upstream's backend (passing, `High`, iteration, forwarding): for 5 routines it is the group with the worst ratio between work and result.

Checks: `unit.sh` 89 tests; `check.sh --self` (45 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (1210 and 6369 tests, same report); `workloads.sh` (33 identical runs).

## 40. State of stage 5 after sections 38 and 39 (16 December 2026)

The two exit criteria are met: Fibonacci below FPC `-O2` (§32) and fewer calls to `_StringRelease` (−27%, §38).

What remains are optional improvements, not criteria: SSA, real linear scan, cancellation of retain/release pairs (measured in §38: it does not pay without an analysis between blocks) and elimination of bounds checks. Of the latter the IR of the whole compiler contains 834 (calls to `_Raise_RangeError`), each made of two comparisons and two jumps; to remove one it has to be proved that the index stays below the length, that is, to tie the loop bound to the length read: without SSA it is a delicate analysis, and it has not been started.

The stages that remain each have an external obstacle: stage 4 (arm64) requires an emulator on this machine, stage 6 (direct binary emission) an assembler API that upstream does not expose.

## 41. Where the time goes: the analysis that stage 5 was missing (16 December 2026)

Before writing more optimizations I measured where the compiler built from the IR spends its time while compiling itself. There is no `perf` here: the sampling is done with gdb, stopping the process with a signal every 12 ms and reading where it is (4328 samples over eight runs; what counts is the thread that receives the signal, so the percentages are indicative, not exact).

| Where | Samples | Share |
|---|---|---|
| `memcpy` | 846 | 19.5% |
| `_StringEquals` | 485 | 11.2% |
| `memset` | 454 | 10.5% |
| Reference counters (`_AtomicAddInt32`/`SubInt32`, `_StringRelease`, `_StringAddRef`, `_ClassAddRef`, `_ClassRelease`) | 559 | 12.9% |
| `StrLen` | 172 | 4.0% |
| `_OrdAt` | 166 | 3.8% |
| Allocator (`SmallGetMem`, `SmallFreeMem`, `StrAlloc`, `DrainRemoteFrees`) | 276 | 6.4% |

**Copies and zeroing (30%).** Almost all of them come from upstream's internal assembler (`DoAssemble`, `EncodeInstruction`, `ParseLine`): the `TParsedLine` record contains three `TOperand` and is copied and zeroed for every line of assembly. These are copies written in the source, not a defect of the generated code: the IR cannot remove them without changing behaviour. It is material for a report to upstream, not for this project.

**Reference counters (13%).** Of the 276 samples inside the atomic operations, 128 (46%) are the retain of `TList<T>.Get` on just two lists, and another 25 the corresponding release in `TLinker.FindSymbol`: the loop that looks for a symbol by walking a list. `Get` returns the object with one extra reference, as the calling convention requires, and the caller releases it immediately afterwards. To cancel that pair one must first expand `Get` in the caller (inlining) and then prove that nothing between retain and release can free the object. Maximum gain: about 4% of the time, that is, less than the measurement noise (±5% from one run to the next).

**Object parameters.** The other pair that can be eliminated is the retain on entry and the release on exit of a parameter passed by value. It is safe only in routines that call nothing: there are 67 of them out of the 1391 that have that retain (75 pairs out of 1857), and in the samples they do not appear among the callers that weigh.

**Bounds checks: zero.** A trial build that emits no check at all (not valid, it only serves as a ceiling) compiles the compiler in the same times: 16.7–18.6 s against 16.7–18.4 s, identical output. Eliminating them with an analysis cannot give more than that.

**Conclusion.** None of the remaining optimizations of stage 5 (SSA, linear scan, retain/release pairs, bounds checks) can move the time of this workload in a measurable way: the time is in the runtime code and in the assembler's record copies, which the IR reproduces but does not decide. Stage 5 closes here. What does pay off is bringing to the IR the hot routines that are still upstream's: `DoAssemble`, the heaviest, is one of the eight held back by interfaces.

## 42. Interfaces: from 3145 to 3150 routines (16 December 2026)

A value of interface type is made of two words: the object and the method table with which its class answers the interface (`itab_<Classe>_<Interfaccia>`). The lowering now covers the forms the compiler needs:

- **Parameter by value**: the two words arrive in two consecutive registers; the routine keeps them in a 16-byte block of the frame, takes a reference to the object on entry and releases it on exit, like upstream. The block is declared as a record with one reference-counted field, so the exit and the unwinding of an exception release it without dedicated code.
- **Local variable**: same block, zeroed on entry.
- **Method call**: the arguments first, then the two words; the address is read from the table at the method's position in the interface and the object goes as `Self`. A local or a by-value parameter keeps the object alive by itself, so no extra reference is needed (it is upstream's `RecvNameIsHeld` rule).
- **Assignment of an object**: the first word like a class variable (retain of the new one, release of the old one), the second with the address of the table. The name of the table is not reconstructed: it is read from the body that upstream generated for the same routine, and if there is more than one there the routine stays with upstream.
- **`nil`**: assignment (release, two zeros) and comparison (on the first word).
- **Argument**: the two words of a variable of the routine, lent; the callee takes its own reference.
- **Result**: the caller passes first the pointer to two zeroed words, the callee writes into them. `V := F()` uses two words of the frame that the frame does not own (if the call raises they stay as upstream leaves them), then the variable releases what it had and takes them.

Left to upstream: `const`/`var` parameters of interface type, receivers that are fields or globals, results of interface type used outside an assignment, conversion of an object to an interface when passing an argument, copy between two interface variables, `Supports`.

Routines recovered: `RegisterDepInits`, `TCompileWorker.CompileUnit`, `TBackendDriver.CreateUnitCodeGen`, `TNativeBackendDriver.CreateCodeGen` and `CreateUnitCodeGen`. `DoAssemble` and `HandleDirective` are no longer held back by interfaces but by something else (the `TParsedLine` record with nested records, a `Float32` local).

Test program: `intfs.pas` (same output; 1006 blocks allocated and 1004 freed in both builds, including the case where an exception crosses a routine with an interface local).

| | Routines from the IR | Out of 3194 |
|---|---|---|
| After section 39 | 3145 | 98.5% |
| After this section | 3150 | 98.6% |

Checks: `unit.sh` 90 tests; `check.sh --self` (46 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (same report in the two builds); `workloads.sh` (33 identical runs).

## 43. Nested records, arrays of records of several types, `DoAssemble`: from 3150 to 3154 routines (16 December 2026)

- **Records with records inside.** The reference-counted fields of a nested record are listed where they are, adding up the offsets, in the order in which upstream walks them (`EmitRecordFieldReleases` descends into fields of record type). Copies, by-value parameters, results and the unwinding of an exception already use that list, so nothing else was needed.
- **`SetLength` on arrays of records of different types in the same routine.** The support routine `__DynElems_<n>` is numbered by upstream and was previously read from the body only if there was one. Now, when there is more than one, it is recognized by what it does: element size and places it releases (read from the half of the routine that releases). Two routines with the same shape do the same thing, so the choice is safe; a body that cannot be read in full is not recognized and the routine stays with upstream.
- **Call through an interface with more than six arguments**: the limit is removed, the emitter already puts them on the stack.

Routines recovered: `ParseLine`, `ResolveToolchain`, `TArm64Assembler.Assemble`, `DoAssemble`.

Test programs: `nestedrec.pas` (1418 blocks allocated, 1416 freed in both builds, including the case with an exception), `recarrays.pas` (5226 and 5224), `intfs.pas` extended with the seven-argument method (1008 and 1006).

| | Routines from the IR | Out of 3194 |
|---|---|---|
| After section 42 | 3150 | 98.6% |
| After this section | 3154 | 98.7% |

**Time.** `DoAssemble` and `ParseLine` are on the hot path, but bringing them to the IR does not move the self-compilation time: five alternating runs, median 17.56 s with the compiler of section 41 and 17.28 s with this one (difference within the noise). It is what section 41 predicted: there the time is spent in copies and zeroing of `TParsedLine` written in the source, which the IR redoes identically. In the same measurement the upstream binary `upstream/compiler/target/blaise` takes 22.0 s.

**Comparison with upstream, redone with binaries built the same way.** The comparison above used the upstream binary already present, built elsewhere. Redone with two binaries produced from the same source and by the same `blaise-mir` command, one without `--mir` (upstream's code) and one with it (3163 routines from the IR), five alternating rounds of self-compilation on a machine that was noisy at that moment: 26.6 / 24.5 / 24.6 / 22.2 / 22.1 s without the IR against 20.6 / 18.8 / 18.5 / 17.5 / 17.6 s with the IR. In every round the IR is 20–25% faster. The sentences "the time does not change" in sections 38, 41 and above compare two compilers built from the IR with each other, not the IR with upstream. It is a wall-clock measurement on a single machine and a single workload: before quoting it outside of here it must be repeated on an idle machine.

Checks: `unit.sh` 90 tests; `check.sh --self` (48 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (same report in the two builds); `workloads.sh` (33 identical runs).

**40 routines remain**: open arrays (5), array index that calls (4), address of something that is not a simple variable (4), `Format` with a float (2), `for … in` (2), `Float32` (3), closures (3), `UpCase` of the result of a call (2, left on purpose), externals with a reference-counted result (2, left on purpose), `Supports` (1) and single cases.

## 44. `for … in` over the bytes of a string: from 3154 to 3156 routines (16 December 2026)

`for B in S do` with `S` a string. The string is read once and kept in a variable that the semantic pass adds to the routine (`__ficoll_<n>`), so the body can change `S`; the index is another added variable. On every iteration: length (zero for the empty string, which is `nil`), comparison, byte at the index. At the end of the loop the variable releases the string and goes back to `nil`; the routine's exit does it for a loop left by `Exit` or by an exception, like upstream. Only the case where the collection is a variable is covered; the other forms of `for … in` (arrays, sets, enumerators, code points) stay with upstream.

Routines recovered: `ContentHashFnv1a64`, `TOPDFEmitter.FNV1a32`.

Test program: `forinstr.pas` (body that changes the string, `Break`, `Continue`, `Exit`, exception; 485 blocks allocated and 483 freed in both builds).

Checks: `unit.sh` 90 tests; `check.sh --self` (49 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (same report in the two builds); `workloads.sh` (33 identical runs).

**38 routines remain** (98.8% from the IR).

## 45. Single cases, first group: from 3156 to 3168 routines (16 December 2026)

- **`UpCase` of the result of a call.** Upstream passes the string to `_OrdAt` and never releases it: the reference is lost. The IR does the same, by choice, so that the two builds free the same blocks (`TLexer.DirectiveName`, `DirectiveArg`).
- **String returned by an external routine.** Upstream treats it like that of a routine of the program: it arrives with a reference that belongs to the caller and is stored without taking another one. Only strings are accepted (`RawDoubleToStr`, `ReadLinkTarget`).
- **`@Rec`** of a record without reference-counted fields that the routine keeps in the frame (`EventNowNs`, `TEvent.WaitFor`) and **`@Obj.Arr[I]`** of an element of an array that is a field (`TByteBuf.AppendBuf`).
- **Array index that executes code.** On a read the index comes first and the array is reached afterwards, as in upstream: the index's code may have replaced the array. On a write the order was already upstream's (fixed array: value, index, place; dynamic: index and check, value, place re-read and re-checked), so it was enough to remove the refusal (`RegisterDriver`, `TPeLinker.SymbolRva`, `DefinedRva`, `TMachOObjectWriter.Finish`).
- **`Free` of an element of a fixed array** or of an array that is a field: release and zeroing at the element's address (`TPeLinker.Destroy`).

Test programs: `tail1.pas` (299 blocks allocated and 276 freed in both builds: the difference is the `UpCase` leak, reproduced) and `callindex.pas` (189 and 187; it includes the index that replaces the array and the index out of bounds).

Checks: `unit.sh` 90 tests; `check.sh --self` (51 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (same report in the two builds); `workloads.sh` (33 identical runs).

**26 routines remain** (99.2% from the IR).

## 46. Single cases, second group: from 3168 to 3178 routines (16 December 2026)

- **Method pointers (`procedure of object`) in a field or in a local.** They are two words, routine and object, and the object is borrowed. Assignment of `nil` (two zeros), of `@Obj.Metodo` (object and routine, the latter read from the virtual table if the method is virtual), of another variable (copy of the two words); `Assigned` looks at the first word; the call through a field of `Self` takes a reference to the object after the arguments and gives it back at the end of the statement, like upstream; `@Variabile` gives its address (`TPeLinker.Create`, `DllOf`, `LinkViaPeLinker`, `TThread.Start`).
- **`var` argument that is an element of an array** of simple values: the address of the element, with the bounds check of a read (the two `EmitFormatCall`).
- **`for` over a variable that other code reaches by address:** read and written in its place at every step (`TX86_64Backend.VarOperand`).
- **Object held by a global variable.** Upstream reads it after evaluating the arguments and retains it for the duration of the call. The IR read it before the arguments and without retaining it: **it was a difference from upstream**, visible if an argument or the method itself replaces the object in the variable (`globalrecv.pas` proves it: it prints `late(arg)`). Now the order and the reference are upstream's, for all the calls of this kind already generated by the IR. In addition, properties with a getter of a global object are accepted, indexed ones too (`FillGenericDepHashes`).
- **Byte of a string that is a field** (`Sec.Data[I]`), with the bounds check (`ParseElfObject`).
- **`PChar` of the result of a call.** As for `UpCase`, upstream never releases that string; the IR reproduces the leak, for the same reason. The case is added to the list of things to report to upstream.
- **`Pointer(@Routine)`** (`_LeakTrackerEnable`).

Test programs: `methodptr2.pas` (188 blocks allocated, 186 freed in both builds) and `globalrecv.pas` (124 and 121: the three fewer are the strings lost by `PChar`, the same in the two builds).

Checks: `unit.sh` 90 tests; `check.sh --self` (53 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (same report in the two builds); `workloads.sh` (33 identical runs).

**16 routines remain** (99.5% from the IR): 2 with `Format` of a float, 5 with open arrays, 4 with `Float32`, 3 tied to closures, `CopyStream` (`Supports`) and `TElfObjectWriter.Finish` (local fixed array of objects).

## 47. `Float32`, open arrays and last single cases: from 3178 to 3191 routines (16 December 2026)

- **`Float32`.** The IR already had the `f32` type; the emitter was missing. A 32-bit value sits where an integer would sit, in the low half; no operation computes on it except the two conversions (`fptrunc` = `cvtsd2ss`, `fpext` = `cvtss2sd`): computations are done at 64 bits, as in upstream. Parameter and argument travel in the `%xmm` registers. In the lowering: parameters, locals, `Float32(X)`, reading where a 64-bit value is needed (the two `SingleBits`, the two `HandleDirective`).
- **Open arrays.** The parameter is two words: where the elements start and the last index. Callee side: `High`, `Length`, `Low`, reading an element with the bounds check that upstream does (unsigned index less than the last plus one); only `const array of string`. Caller side: only a list of strings written in the program, placed in a block of the frame (upstream makes room on the stack). A computed element was not accepted in this increment (it is as of §49). *Correction:* it was written here that upstream loses a reference in that case; it was a wrong reading of the asm. The reference that upstream takes is the only one a freshly made string receives, and it is given back after the call: 50 calls with computed elements, 356 blocks allocated and 354 freed, no leak (`IndexStr`, `IndexText`, `JoinStr`, `DefinePointerAliases`, `RegisterBuiltins`).
- **`Format` with a 64-bit float**: tag 2 and the bits of the value (`FloatSigDigits`, `FloatToStrF`).
- **Fixed array of objects or of strings as a local**: a block of the frame whose elements are released on exit in order, at the place the variable has among the others, like upstream (`TElfObjectWriter.Finish`). The test program verifies it with a destructor that records the order.
- **`Supports(Obj, IIntf, Dest)`**: `_ImplementsInterface`, then `_GetItab`; reference to the object, release of what the destination held, table and object stored in this order (`CopyStream`).

Test programs: `f32vals.pas`, `openarr.pas` (it includes the index out of bounds), `tail2.pas`; same output and same blocks as upstream. The unit test that expected the refusal of `Float32` now verifies the two conversions.

Checks: `unit.sh` 90 tests; `check.sh --self` (56 programs, identical self-recompilation, same blocks allocated and freed); `suite.sh` (same report in the two builds); `workloads.sh` (33 identical runs).

**3 routines remain**: `TPeLinker.CollectUnwindRanges` and its two closures.

## 48. Closures: all 3194 routines from the IR (16 December 2026)

The last three routines were `TPeLinker.CollectUnwindRanges` and its two closures. The case covered is the one that was needed, and only that one: **closures that share nothing with the routine in which they are written, or only `Self`**. No variable of the routine then lives in the environment. A closure that captures a local or a parameter, a block environment, `[Weak Self]`, a closure assigned to a variable or received as a parameter stay with upstream.

- **The routine that contains them.** In a method upstream creates an environment with `Self` anyway: `_ClassAlloc` with the cleanup routine `_FieldCleanup_…__env_N`, a reference held by the frame, `Self` stored. If a closure really uses `Self` the environment takes a reference to it, which the cleanup gives back; otherwise upstream marks the field as not reference-counted and nobody touches the count. On exit the environment is released first, before the locals.
- **The closure passed where it is written.** The two words that the semantic pass reserves for it (routine and environment) are a block of the frame that owns the reference to the environment: release of what was there, address of the lifted routine, environment with one extra reference (or `nil` outside a method); the call gets the address of the two words.
- **The lifted routine** (`__closure_N`): an ordinary routine whose first parameter is the environment; in a method `Self` is read from there, borrowed.

The reference to `Self` was missing in the first draft: the test program (`closures.pas`, with a closure that reads a field of `Self`) hit a segmentation fault on the second call, and the comparison with upstream's asm showed the difference. Without that closure in the test program the error would not have been seen, because the compiler's closures do not use `Self`.

Test program: `closures.pas` (outside a method, in a method, two closures in the same routine, exit by exception): same output, 1403 blocks allocated and 1401 freed in both builds.

Checks: `unit.sh` 90 tests; `check.sh --self` (57 programs; the compiler with **3194 routines from the IR and 0 from upstream** recompiles the compiler identically; same blocks allocated and freed; frames 957760 bytes against 1274240); `suite.sh` (same report in the two builds: library 1210 tests OK, compiler 6369 tests with the single failure that upstream has too); `workloads.sh` (33 identical runs).

**What it means and what it does not.** Every routine of the Blaise compiler is now generated from the IR on x86-64 Linux. It does not mean that the IR covers the whole language: every form not covered continues to be refused and left to upstream, and a program other than the compiler may still have some. Still out: arm64 (the emulator is needed) and stage 6.

To report to upstream, if and when it is decided to do so (nothing has been sent): the string lost by `UpCase` and by `PChar` on the result of a call; the per-line copies of `TParsedLine` in the assembler. *Correction:* this list also contained a leak on the computed elements of a literal passed to an open array; it does not exist (see the correction in §47) and must not be reported.

## 49. Beyond the compiler: the test suites as the measure (16 December 2026)

With the compiler entirely from the IR, the measure of coverage moves to the two largest programs we have besides it: the test runner of the standard library and that of the compiler's tests. Compiled with `--mir --mir-report`, at the start they left **1451 routines** to upstream (1117 out of 4403 the first, 334 out of 10406 the second). The reasons for refusal, counted, say where to begin.

First increment, from 1451 to **936** (889 and 47):

- **Open arrays, in general.** Integer, boolean, character, enumeration and string elements, each at its own width; `const` or by-value parameter (upstream does not copy the by-value one either). Caller side: list with computed elements, evaluated at the place the argument has among the others; empty list (last index -1); dynamic array (its elements and the length minus one); forwarding of a received open array. A freshly made string placed in the list receives its only reference there, given back after the call: no leak (see the correction in §47).
- **Globals with the same name in several units.** The label could not be decided and the routine stayed with upstream. Now, among the possible labels, the one that counts is the one named by the body upstream made for that routine, if it names only one (`TAsmModule.RoutineNames`): as for `itab_` and `__DynElems_`, the backend's rule is read and not redone.
- **Built-ins**: `PosEx`, `GetTempDir`, `Int64ToStr`.

Test programs: `openarr2`, `openarr3`, `openarr4` (evaluation order), `builtins5`: same output and same blocks in the two builds.

Checks: `unit.sh` 90 tests; `check.sh --self` (the compiler, 3194 routines from the IR, recompiles itself identically; same blocks; frames 957760 bytes against 1274240); `suite.sh` — which here is the real check, because it executes exactly the routines just moved to the IR: same report in the two builds (library 1210 tests OK; compiler 6369 tests with upstream's single failure); `workloads.sh` 33 identical runs.

Remaining, in order of frequency: `class of` parameters and values (about 130), routines without an ordinary body (82, the atomic ones), writing a character into a string received by reference (57), record methods (93), members of a global (48), `var` parameters of fixed arrays (58), closures that capture variables (44).

## 50. Class references, characters in strings, and a defect in nested routines (16 December 2026)

Second increment on the measure of the two suites: from 936 to **803** routines left to upstream (758 and 45).

- **Class references (`class of`) as values.** The value is the address of `typeinfo_<classe>`: a simple pointer, nothing reference-counted. Parameters, locals, results, fields, the name of a class used as a value, the `=`/`<>` comparison (also with `nil`), which upstream does on the low 32-bit halves and the IR repeats. The call through a class reference (`C.Create()`) stays with upstream.
- **Writing a character into a string variable** (`S[I] := …` on a local, on `Result`, on a `var` parameter): index, byte, then `_StringUnique` on the string, put back in its place, check (empty string or index beyond the length: `_Raise_RangeError`) and write.
- **A defect that was already there.** A nested routine that uses a `var` or `out` parameter of the routine that contains it receives from upstream the frame slot that holds the address, and follows it twice; the IR passed it the address itself. The case does not occur in the compiler, so self-recompilation could not see it; `suite.sh` saw it as soon as `TScramServer.HandleClientFinal` moved to the IR (segmentation fault in the library runner). Now the IR keeps the address in a frame slot and passes that. The `nestedref` program covers it: with the previous build it hits a segmentation fault, now it gives upstream's output and blocks. **The builds published before this commit have the defect** for programs with that form.
- **A mistake of mine in the previous commit**, already corrected in `cf2d389`: the new test program had taken the name of an existing one (`builtins2`) and had replaced it.

Test programs: `classrefs`, `strwrite` (also the two index errors), `nestedref`.

Checks: `unit.sh` 90 tests; `check.sh --self` (64 programs with the same blocks; the compiler, 3194 routines from the IR, recompiles itself identically); `suite.sh` same report in the two builds (library 1210 tests OK; compiler 6369 tests with upstream's single failure); `workloads.sh` 33 identical runs.

To be noted, not verified further: upstream compares class references at 32 bits (`cmpl`); with addresses beyond 4 GB two different classes could turn out equal. Possible report, to be verified first.

Remaining (803): routines without an ordinary body (82, the atomic ones), record methods (`TAtomicInt64`, `TUuid`, `TRandom`: about 94), members of a global (48), built-ins (`Move`, `FillByte`, `Sleep`, `GetTempFileName`, `DoubleToStr`: about 41), `var` parameters of fixed arrays (about 60), closures that capture variables (44), a global `GHandler` still ambiguous (24), `Int32` cast of a pointer (19), calls through a class reference (15), and a tail of single cases.

## 51. New goal: independent generator and binary emission (16 December 2026)

**Decision.** The goal is no longer "zero refusals in the two suites" but **level B**: upstream no longer generates either code or data, and neither assembles nor links. Of upstream there remain, used as a library and not modified: lexer, parser, semantic analysis, unit loading, and the sources of the runtime and standard library. It also remains as the **reference for comparison** in the checks, not as a piece of the compilation.

### Correction to §48: "all 3194 routines" is not the whole compiler

The driver counts and lowers the routines it meets while walking the declarations. In the compiler's binary the code labels are **4777**. Besides the 3194 there are:

| What | How many | Today |
|---|---|---|
| Methods of the instances of generic classes (`TList<…>`, `TDictionary<…>`, …) | about 1135 | never walked: always upstream's |
| Nested routines | about 46 | never walked as routines in their own right |
| `main`, `blaise_program_teardown` | 2 | upstream's |
| Routines made by the backend: `_FieldCleanup_*` (348), `__DynElems_*` (6), `itab_*` in the code (28), initialization and finalization of the units (18) | 400 | upstream's |

So §48 is to be read like this: **3194 of the roughly 4375 routines with a Pascal body** (73%), not all of them. The suites have the same gap, on top of the refusals counted in §50.

### What is missing, by parts

1. **Walk everything.** Generic instances and nested routines in the count and in the lowering. From here on the total is the true one.
2. **The whole language in use.** Zero refusals on the compiler and the two suites (the phases of the previous plan: built-ins, record methods, globals, fixed arrays, interfaces, closures that capture, tail). The 82 routines in hand-written assembly are copied as they are.
3. **Routines that the backend invents.** Field cleanup, release of elements, interface tables, initialization and finalization of the units, `main`.
4. **Data.** String pool, type information, vtables, tables of published methods, class names, globals, per-thread variables, constant tables, imports, unwind tables, debug information.
5. **Whole module without upstream (level A).** `blaise-mir` writes all the assembly; a form not covered becomes a compilation error. Upstream's generator is no longer called.
6. **Our own x86-64 encoder.** From instructions to bytes, verified byte for byte against upstream's assembler on the same text.
7. **Our own ELF objects and linking.** Including the runtime objects (today compiled by calling the upstream compiler) and dynamic linking with libc when needed.
8. **`blaise-mir` compiles itself.** The upstream compiler removed from the build as well.

### Order and verification

In the order written: every part keeps the check chain green (`unit`, `check --self`, `suite`, `workloads`), which compares output and blocks allocated and freed with upstream. Up to part 5 the fallback to upstream stays on and measures what is missing; at part 5 it is switched off. Part 6 has an exact comparison (same bytes); part 7 is verified on execution.

### Size, stated plainly

Upstream's backend is about 30,000 lines, assembler, ELF writer and linker another 8,000; ours today has 13,000 and covers the routine bodies. Parts 1–5 are weeks of work, parts 6–8 more weeks. Outside the goal: arm64, Windows, macOS, a front-end and runtime of our own (level C).

A form that would force a divergence from upstream in behaviour can no longer be "left to upstream" after part 5: it must be decided case by case, and reported.

### The cost that remains forever

Runtime and standard library remain upstream's, and the runtime reads structures that upstream generates today: vtables, type information, method tables, string and array format, exception tables. At level B we write them ourselves, and they must be equal to its own. Today a change by upstream in one of these arrives for free by moving the pin; afterwards it will have to be redone by hand, and a misalignment gives errors at run time, not at compile time. The same holds for every new form of the language: without a fallback it is an error until we cover it.

How it is kept under control:

- **The pin stays fixed and is moved rarely**, by decision and not by habit.
- **Upstream's generator stays in the checks as the reference for comparison.** At every move of the pin a check compares, program by program, the data we write with the data upstream writes (same labels, same bytes in the data sections), in addition to the check chain. A changed structure shows up there, before it does at run time.
- The fallback to upstream stays available behind an option, to know at once which new forms are missing after a move.


## 52. Part 1 of §51: the driver walks everything (16 December 2026)

The driver now also lowers the methods of the instances of generic classes and records, the instances of generic methods (the `GenericInstances`, `GenericRecordInstances`, `GenericMethodInstances` lists of every unit and of the program) and the routines declared inside another one. An instance listed by several units is lowered only once.

**The true total on the compiler is 4377 routines with a Pascal body: 4008 from the IR (91.6%), 369 still upstream's.** The 814 more that passed without writing a line of lowering are almost all methods of `TList<T>` and `TDictionary<K,V>`.

The 369 left: parameters that are closures (273: `Where`, `Sort`, `Map` and the like of the collections), nested routines that use variables of the routine that contains them (46), open array parameters of objects (40), generic routines (2), address of something that is not a variable (8).

Checks: complete check chain green; the compiler with 4008 routines from the IR recompiles itself identically, with the same blocks allocated and freed; the two suites give the same report.

Together, recorded in the previous commit: `Move`, `FillByte`, `Sleep`, `GetTempFileName`, `DoubleToStr`, `Pointer` of a class reference, cast of an address to an integer (program `builtins6`).

## 53. Closure parameters, bodies of nested routines, open arrays of objects: 4361 out of 4377 (16 December 2026)

- **A closure received as a parameter.** The address of the two words (routine, environment) arrives; the routine keeps a copy of them in the frame that owns nothing. The call is that of a method pointer: arguments, environment read and retained, call with the environment first, environment given back. Passed to another routine, the address of the copy goes.
- **The body of a nested routine.** The places of the variables of the routine that contains it arrive before its parameters, in the order of `CapturedVars`. `Self` is read once from the place received; for a `var`/`out` parameter of the parent the place holds the address, read once on entry; every other variable is used through the place. Only one level of nesting.
- **Open arrays of objects and pointers**, on the side of whoever receives them, and passed from a dynamic array or forwarded.

On the compiler: **4361 routines from the IR out of 4377**; 16 remain. In the two suites, with the true count: 16,123 from the IR, 930 to upstream (of which 82 in hand-written assembly).

§51 now has a paragraph on the permanent cost of level B (alignment to the runtime's structures at every move of the pin) and on how to keep it under control.

Test programs: `closureparams`, `openarr5`; `nestedref` now also exercises the nested bodies. Complete check chain green: the compiler with 4361 routines from the IR recompiles itself identically, same blocks; the suites give the same report.

## 54. The compiler: 4375 routines out of 4375 (16 December 2026)

The last 16: a nested routine that calls itself or one declared beside it (it passes the places it received), the address of what a pointer points to (`Move(P^, Q^, N)` in `TDictionary.Compact`), and two generic method templates (`TList<T>.Map<R>`, `Reduce<R>`) that the driver counted but for which no code exists: it exists only for their instances.

**Every routine of the compiler with a Pascal body is now generated from the IR: 4375 out of 4375**, on the total that includes generic instances and nested routines. In the compiler, only the 400 routines that the backend invents, `main` and the program's finalization remain upstream's: they are part 3 of §51.

`blaise-mir` itself, compiled with `--mir`: 4716 routines out of 4743; the 27 missing are two forms (`Inc` on an array element, list of objects written in a call with an open array).

Test program: `nestedsib`. Complete check chain green.

## 55. blaise-mir itself: 4743 out of 4743 (16 December 2026)

- **`Inc`/`Dec` on an integer element of an array** (dynamic or fixed, local or field): the place is found and checked once, then the step, then read, add and write at the element's width.
- **List of objects written in a call** (`Call('x', [A, R(N), TOp.Create(1)])`): the list borrows; an object created for the list lives until the end of the statement and is given back there from last to first (upstream's `DeferNativeRelease`), after the temporaries of the ordinary arguments, which are given back at the call.

`blaise-mir` compiled with `--mir`: **4743 routines out of 4743**. The compiler: 4375 out of 4375. In the two suites 895 routines remain with upstream (857 in the standard library one, 38 in the compiler one), 82 of which in hand-written assembly.

Test programs: `incelem`, `openarr6`. Complete check chain green (70 programs).

## 56. The true count, record methods, records through pointers and closures (16 December 2026)

**The count was still optimistic.** The walk did not meet the methods of non-generic records: they were neither "from the IR" nor "kept", simply absent. The report now starts from upstream's assembly: it counts every routine it contains, and says how many the walk did not meet (`unmet`), separating those that the backend invents (`_FieldCleanup_*`, `__DynElems_*`, `itab_*`, `main`). On the compiler: 4743 routines in the assembly = 4375 from the IR + 349 of the backend + 19 (initialization and finalization of the units, finalization of the program). The "4375 out of 4375" holds. In the standard library it does not: the record methods were 212.

- **Record methods.** `Self` is the address of the record; with a record result the place of the result comes before `Self`; a `static` method has no `Self`. The call passes the address of the record: a local, a parameter, a field, a global.
- **Record through a pointer** (`P^ := V`, `V := P^`, it is the `TList<T>` of a record with reference-counted fields): the usual copy, one more reference to what the source holds, one fewer to what the destination held, then the bytes.
- **Record passed to a closure**: its address goes, the callee copies it.

In the two suites: from 1000 (true count) to 671 routines left to upstream.

Test programs: `recmethods`, `genrecs`. Complete check chain green (72 programs).

## 57. Fixed-size arrays as parameters and results; temporary records given back at the call (16 December 2026)

- **Fixed arrays with nothing reference-counted.** They travel like records: by address in every passing mode; whoever receives them by value or `const` makes a copy of them in the frame; a result is written in the place the caller passes first, zeroed before the arguments are evaluated. `A := B` between whole arrays copies the bytes. A result of 16 bytes or less stays with upstream: I have not looked at how it is returned.
- **A record returned by the call of an argument** is given back when the call that uses it returns, as upstream does, and not at the end of the statement: `if P(Get(I)) then Exit` no longer leaves anything pending on exit.
- **The routines written in assembly** (`assembler; nostackframe`, 82 in the standard library) are counted separately in the report: there is nothing to generate, the text stays as it is.

In the two suites: 500 routines left to upstream (462 + 38).

Test program: `fixedarr`. Complete check chain green (73 programs).

## 58. Small sets, construction through a class reference, AfterConstruction (17 December 2026)

- **Sets of up to 64 members.** They are a 32- or 64-bit mask, unsigned: variables, fields, parameters and results like any integer of that width. Union, difference and intersection are `or`, `and not`, `and`; equality compares the masks; `X in S` reads the bit, and finds nothing for a member beyond the width of the set; a literal adds up the members known at compile time and then the bit of each one computed at run time; `Include`/`Exclude` change the place. Inclusion (`<=`, `>=`) and wider sets (a byte map managed by the runtime) stay with upstream.
- **`C.Create(...)` with `C` a class reference**: `_ClassCreate` makes the instance from the type information, with the first reference already taken; constructor and `AfterConstruction` go through the instance's method table.
- **`AfterConstruction` after a constructor called by name**: the implementation that the class has in the table, called by name; `TObject`'s is empty and is not called.

In the two suites: 417 routines left to upstream (394 + 23).

Test programs: `smallsets`, `metacreate`. Complete check chain green (75 programs).

## 59. Closures that share variables with the routine, address of a fixed array (17 December 2026)

- **Closure environment.** When a closure uses variables of the routine in which it is written, those variables live in a reference-counted block (the environment) that the routine allocates on entry and releases on exit; the closure receives it as a hidden first parameter. A shared **local** no longer has a place in the frame: it is the field of the environment. A shared **parameter** keeps its place and its reference, and the value is copied into the field, which takes a reference of its own (given back by the environment's cleanup). From there on routine and closure read and write the same field. Left to upstream: block environments (closure inside a loop), `[Weak Self]`, a shared `Result` or by-reference parameter.
- **`@A` with `A` a fixed array of simple values** (variable, field): the address of the first element. It also covers `FillByte(Self.FBlock, …)`.
- Corrected an ownership flag left as it was by a class reference used as a value (`Hmac(TSha256Digest, …)`): it refused routines that had nothing owned.

In the two suites: 337 routines left to upstream (314 + 23).

Test programs: `closureenv`, `closureenv2`, `arrayaddr`. Complete check chain green (78 programs).

## 60. Results in two registers, 32-bit floating-point values (17 December 2026)

- **16-byte records made of integers** (`TUuid`, pairs of `Int64`): they are returned in `rax:rdx`. For this the IR has a two-value `ret` and `callhi`, which reads the second word right after a call (the verifier requires that it follow it). Upstream always moves sixteen bytes, even for a record of 9–15: those stay with upstream, like records of 1, 2 or 4 bytes.
- **A value put into a `Float32` place** that is not already 32-bit (a `Float64`, an integer, a literal): computed at 64 bits and narrowed where it is written.

In the two suites: 300 routines left to upstream (277 + 23).

Test programs: `pairresult`, `float32conv`. Complete check chain green (80 programs).

## 61. Open arrays: `var`, float and record elements; fixed arrays of records (17 December 2026)

- **`var` open array parameter**: same shape as the others (start of the elements, last index); writing an element does index and check, then the value, then the write, in upstream's order. `Inc`/`Dec` and `@` on an element.
- **`Float64`, `Float32`, record elements** read where the caller keeps them.
- The **index check** that the semantic pass puts around the index of an open array (`__IndexCheck(I, High(A))`) is lowered like that of fixed arrays: it holds wherever the index is needed.
- **A fixed array passed to an open array parameter**: its address and the last index counted from zero. List of floats written at the call.
- **Fixed arrays of simple records** (locals, fields, parameters): treated like fixed arrays of simple values.

In the two suites: 258 routines left to upstream (237 + 21).

Test programs: `openarr7`, `fixedrecarr`. Complete check chain green (82 programs).

## 62. Interfaces in fields, module variables and `const` parameters (17 December 2026)

The two words of an interface value (object, method table) are read and written wherever they are, no longer only in the variables of the routine:

- **Where they are.** A variable of the routine keeps them in the frame; a field has them side by side; a module variable has a label for each (`<nome>_obj`, `<nome>_itab`).
- **Call through a field or a module variable**: the two words are read after the arguments and the object takes a reference for the duration of the call (the call may give the place another object). Only a local variable or a by-value parameter do without it, because they already hold the reference.
- **Assignment** to a field or to a module variable: from `nil`, from an object (with the table of its class), from the result of a call, from another interface value (the object takes a reference, the place gives back its own, then the two words are copied).
- **`const` parameter**: the two words in a block of the frame, without a reference of its own; a call through it takes one for its duration.
- Passing as an argument and comparison with `nil` from fields and module variables.

In the two suites: 179 routines left to upstream (158 + 21).

Test programs: `intfplaces`, `intfglobal`. Complete check chain green (84 programs); one unit test updated for the register numbering.

## 63. Constructor as a statement, `cdecl` pointers, fixed arrays in fields (17 December 2026)

- **`TFoo.Create(...)` as a statement**, with the result discarded: semantic analysis makes it a construction through the class as a value; the runtime creates the instance with the first reference, constructor and `AfterConstruction` go through the method table, and the reference is given back at once (the object is destroyed there).
- **Call through a variable of `cdecl` procedural type**: on System V it is the target's own convention (for upstream `ForeignDiffers` is false), so the call is the ordinary one. These were the OpenSSL wrappers of the standard library (46 routines).
- **Whole fixed array assigned to a field** (of `Self`, of another object, of a record): its bytes, with `memcpy`, like upstream.
- Interface field of another object: assignment with the rules of §62.

In the two suites: 114 routines left to upstream (93 + 21).

Test programs: `ctorstmt`, `cdeclptr`. Complete check chain green (86 programs).

## 64. Reference-counted thread variables, square root and mathematical functions, `varargs` externals (17 December 2026)

- **Thread variable that holds a reference-counted value** (object, string) or that is a record: upstream gives it a node (`_tvn_<etichetta>`) and every routine that names it, on any path, calls `_ThreadVarArm` with that node on entry, so that the thread gives the value back when it ends. The IR builder marks the entry point (`ArmMark`) and inserts one call per node there (`ArmNode`) when the lowering meets the variable. The presence of the node in the assembly says whether arming is needed. Read, write and method call then follow the rules of a module variable, at the address in the thread.
- **`Sqrt`**: new IR operation `fsqrt` (`sqrtsd`, like upstream). **`Ln`, `Cos`, `Sin`, `Exp`**: the runtime routines (`_BlaiseLn`…).
- **`varargs` external** (`fcntl`): the arguments beyond the declared ones are passed at full width, integers and addresses only (upstream does not set the float count in `%al`).
- **Record with reference-counted fields passed as `out`** from a field or from a local: upstream passes only the address; the refusal is removed.

In the two suites: 95 routines left to upstream (74 + 21).

Test programs: `threadobj`, `threadrec`, `mathcalls`. Complete check chain green (89 programs).

## 65. Attribute RTTI, conditions that hold a record, addresses (17 December 2026)

- **Attributes**: `HasClassAttribute`, `GetClassAttribute`, `HasMethodAttribute`, `GetMethodAttribute`, `MethodAttributeCount`, `GetMethodAttributeAt` call the runtime routine of the same name with the class as a value, then the attribute's class or the method's name, then an index. The attribute returned is borrowed.
- **`MethodAddress`** (non-literal name), **`GetTempFileName`**, **`Exec`**.
- **Condition of an `if` that reads a field of the record returned by a call**. Upstream behaves in two ways, verified on the assembly: with a written receiver (`K.Give().Oid`, `Items[I].Oid`, a property) it gives back what it read right after the comparison, before the jump; without a written receiver (`Make().Name`, `Give().Oid` inside a method) it keeps it until the end of the statement, and an `Exit`/`Break`/`Continue` in the branch leaks it. The IR empties the condition's blocks before the jump in the first case (the routines move to the IR even with a jump in the branch); in the second the routine with the jump stays with upstream, with its leak (`mrecords`, `condrecord2`). A first attempt that always emptied was stopped by the check chain: `mrecords` freed one block too many.
- **`@`**: record that is a field (also behind a pointer), module record, local record with reference-counted fields, character of a string variable (index, `_StringUnique` put back in the variable, check on the length, like upstream).

In the two suites: 68 routines left to upstream (54 + 14).

Test programs: `attrrtti`, `condrecord`, `condrecord2`, `addrplaces`. Complete check chain green (93 programs).

## 66. `as` and `for … in` over an enumerator (17 December 2026)

- **`Obj as TClass`**: the object itself, after `_IsInstance` has said that it is of the class; otherwise `_Raise_InvalidCast`. The reference stays with whoever had it.
- **`for X in Coll`** with `Coll` a class that has an enumerator: the enumerator that `GetEnumerator` hands over goes into the variable that the front-end created for it (released on exit from the routine); on every iteration `MoveNext` and, if true, `Current` into the loop variable, without an extra reference. A collection returned by a call is kept in the same way (`__ficoll_N`). `Break`, `Continue` and `Exit` from the body. Still out: record, interface, fixed array, closure elements.

In the two suites: 63 routines left to upstream (52 + 11).

Test program: `ascastenum`. Complete check chain green (94 programs).

## 67. Closures as values (17 December 2026)

A closure is two words: the routine and the environment (at +8), which is a reference-counted object.

- **Where they are**: a variable of the routine, the copy of a received parameter, a field (of `Self` or of another object), a module variable. `ClosurePlace` gives its address.
- **Assignment** (`AssignClosure`): from another place, the source's environment takes a reference, the destination's gives it back, then the two words; `nil` gives back the environment and zeroes; a closure written in place goes directly into the variable (local or module) and, for a field, first into the two words that the front-end reserves for it and copied from there. Like upstream.
- **Call** through a field of `Self`, a module variable or a local: arguments, then the environment with a reference held until the end of the statement, then the routine. Also as a statement (`FProc()`).
- **`Assigned(F)`**: the first word.
- **Argument**: the address of the two words of any place, not only of a received parameter.

Still out: the result of closure type, `nil` as an argument, the comparison with `nil`, the call `Obj.Campo()`.

In the two suites: 53 routines left to upstream (42 + 11).

Test programs: `closureval`, `closureval2`. Complete check chain green (96 programs).

## 68. Closure results, strings kept alive, small cases (17 December 2026)

- **Result of closure type**: it is returned in the two result registers. The caller sets it down in two words of the frame, belonging to that call, which own the reference to the environment. Into a variable (local or module): the two words, then the release of what the variable held. Into a field named by itself in a method: copy as from a variable and release at the end of the statement. Into a field of something written (`B.Fn := Mk(5)`): the two words over the field, **without releasing what it held** — it is an upstream leak, reproduced. As an argument: the address, and release at the end of the statement. As a statement: release of the environment.
- **`nil` to a closure parameter**: two zeroed words of the frame. **Closure compared with `nil`**: the first word. **`Obj.Campo(Args)`** with the field a closure or the address of a routine: the place of the field taken before the arguments, the object not retained.
- **Strings kept alive for the call** (correction, not coverage). Upstream gives a reference for the duration of the call to a string lent to a `const` or by-value parameter when someone else can change it: module variable, field, what a `var` parameter names, a local whose address is taken or that is shared with a nested routine, and every local when the called routine also takes a string by reference (or, in an interface call, any by-reference parameter). The IR did it only for module variables and for the fields of something written: in the remaining cases the called routine could free the string it was reading. The output matched because the freed memory had not yet been reused. Now `PinsStringArg` follows upstream's `ConstStrShape` (`FPinUnsafe` is its `FConstArgUnsafe`). Found by comparing, routine by routine, the calls to AddRef/Release of the two executables; the comparison cannot serve as a gate because the IR deliberately omits AddRef calls with no effect (literals, moves), but it remains useful by hand. The other upstream rules of this kind (string held while an index is evaluated, borrowed base) have not been gone over one by one.
- **Interface call with `var`/`out` arguments**: the address, as in every other call. **`SetLength` on a string field.**

In the two suites: 41 routines left to upstream (30 + 11).

Test programs: `closureret`, `closurenil`, `closurefld`, `stringpin`, `fieldcalls`, `intfpin`. Complete check chain green (102 programs).

## 69. Receivers kept alive, and other single cases (17 December 2026)

- **Receiver kept alive for the statement** (correction, not coverage). A method can drop the last reference to the object it is running on (`Holder.Close()` that does `Holder := nil`). Upstream therefore gives the receiver a reference until the end of the statement, except when the routine already keeps it alive by itself: `Self`, `Result`, a strong local, a by-value parameter. A field, a module variable, an element, what a `var` or `const` parameter names, a variable shared with a nested routine are retained. The IR did it only for module variables and for interfaces. Now `LowerMemberCall` follows upstream's `CallRecvHolds`/`RecvNameIsHeld` (`RecvHeld`, `RecvNameHeld`); no retain inside the operand of a `raise`, like upstream. Verified on sixteen forms, with the same AddRef/Release counts in the two executables.
- Still noted, not gone over: the order between the read of the receiver and the arguments when an argument changes the field from which the receiver is read; upstream's retains around builtins that do not execute user code (no observable effect); `:= nil` on a closure field or an element, where upstream calls AddRef on nil.
- **Record by reference**: a module record and a record element of an array passed to a `var`/`out` parameter.
- **`Pointer(chiamata())`** with an object: the reference is not given back (upstream leak, reproduced). **`Length(chiamata())`** on a dynamic array: measured, then given back.
- **Two-word record taken as a method pointer** (`TRunMethod(M)`): the two words.
- **Character written into a string field** (`FS[I] := B`, `Obj.FS[I] := B`): index, byte, then `_StringUnique` on the field.
- **Fixed array returned by a call and given to a field**: zeroed block of the frame, call, then the bytes into the field.
- **Indexed member of a member of a module variable** (`GW.Tasks[I]`).

In the two suites: 30 routines left to upstream (20 + 10).

Test programs: `refargs2`, `strfieldchar`, `recvhold`. Complete check chain green (105 programs); one expectation of the unit tests updated.

## 70. Sets beyond 64 members, fixed arrays of reference-counted records (17 December 2026)

- **Sets of more than 64 members** (`set of Byte`): a bit map of at most 32 bytes, treated like a fixed array of bytes (`IsBigSet`, accepted by `IsPlainStaticArray`): zeroed block of the frame for a local, own copy for a by-value or `const` parameter, result in the caller's block. `LowerBigSet` gives the address of the map: a literal is built member by member with `_SetInclude`, a union goes into a block of its own with `_SetUnion`, the rest is the place of the variable, of the field or of the result. `in` calls `_SetIn`, and gives false beyond the width. Difference and intersection remain refused.
- **Local fixed arrays of records with reference-counted fields** and **of dynamic arrays**: `CountedArrayFields` lists the reference-counted fields of every element, and all the rest (zeroed block, release on exit and under exception) was already there.
- **Array that is an element of another array**: read (`Table[K][J]`) through `ArrayStorage`; written, with the inner array read only once before index and value, like upstream.
- **Reference-counted element passed by reference** (`Wipe(Table[K])`, `Swap(Names[0], Dyn[1])`).

In the two suites: 16 routines left to upstream (9 + 7): closures and nested routines (11), `for … in` (2), local types (1), plus two to be re-measured.

Test programs: `bigsets`, `recarr2`, `elemrefs`. Complete check chain green (108 programs).

## 71. `for … in` over sets, arrays and record elements (17 December 2026)

- **Over a set**: the set is evaluated once into a variable that the front-end has already prepared; an index tries every possible member in order and the body runs for those present (`_SetIn` for sets beyond 64 members).
- **Over a fixed or dynamic array** of one-word values, strings or objects: a loop index, the element read where it is, without a bounds check; for a dynamic array the length is re-read on every iteration, like upstream. Array given by a call, record elements: refused.
- **Enumerator that gives a record** (`for M in TList<TMatch>`): the call to `Current` writes into the loop variable, which first gives back what it held.

In the two suites: 13 routines left to upstream (7 + 6), all closures, nested routines or local types.

Test programs: `forinkinds`, `forinsets`. Complete check chain green (110 programs).

## 72. Part 2 closed: zero routines left to upstream in the two suites (17 December 2026)

The last thirteen:

- **Nested routines at several levels.** A routine inside another that is itself nested receives the places of the variables it uses like every nested one; the one in the middle passes on the places it received and gives the address of its own (`CaptureAddress`). The type of the variable is looked up by climbing the routines that enclose it.
- **Open array as a parameter of a nested routine**: no difference in the passing, the places of the variables come first.
- **Types declared inside a routine** that are only names for values (procedures, pointers, integers…). Local classes, records and interfaces remain refused.
- **Record captured by a closure**: if it has nothing reference-counted it lives in the environment like the other shared variables.
- **Variables declared in a block** (`var X: T := …` as a statement). Every time the statement runs the variable starts over: it gives back what it held and is zero. If a closure shares it, the statement makes a new environment (the one from the previous iteration is given back) and the variable lives there: it is the "one copy per iteration" idiom. The place of the block's environment is a managed slot of the frame, after that of the routine's environment, as in upstream.
- `Pointer(V)` with `V` a variable that holds the address of a routine.

**Measure.** Standard library suite: 5362 routines from the IR, 0 left. Compiler suite: 11710, 0 left. Compiler: 4375, 0 left. Remaining upstream's, in every program: the routines written in assembly (82 in the library suite, copied as they are by decision), and those that the backend invents — `_FieldCleanup_*`, `__DynElems_*`, `itab_*`, `main`, initialization and finalization of the units, `blaise_program_teardown`, `_tvf_*` — which are part 3.

Test programs: `closurerec`, `blockvars`, `nesteddeep`. Complete check chain green (113 programs).

## 73. Part 3, first step: the field cleanup routines (17 December 2026)

The first routine that no declaration represents: `_FieldCleanup_<T>`, which the runtime calls when the last reference to an instance goes away. New unit `mir.synth.pas`: it builds the function directly in the IR from the shape of the type, following upstream's path (`EmitFieldCleanupFn`, `EmitRecordFieldReleases`):

- first the destructor, that of the class or of the nearest ancestor that declares one, with a direct call;
- then the fields in the order of the type (inherited ones included): string, dynamic array, object, interface (the object word), closure (the environment, second word), nested record field by field, fixed array element by element; each word is released and then set to zero; `weak` field → `_WeakClear`; non-retained field skipped.

The driver installs them (`MirInstall`) for the declared classes, the generic instances, the closure environments (of routines and of blocks) and for `TObject` and `TCustomAttribute`. Option `--mir-no-made` to leave them to upstream when hunting for a fault. The report distinguishes "made here" from "made by the backend and left" and lists the latter (`upstr`).

**Measurement.** Library suite: 541 built here, `main` remains. Compiler suite: 637, `main` remains. Still upstream's: `main`, unit initialization and finalization, `blaise_program_teardown`, `_tvf_*` (and `__DynElems_*`, `itab_*` where they appear).

Test program: `cleanups`. Full check chain green (114 programs).

## 74. `main`, teardown, unit sections, thread variables (17 December 2026)

The statements that are not the body of any routine — those of the program, the `initialization` and the `finalization` of a unit — go through the normal lowering as the body of a routine with no parameters and no variables (`LowerSection`), between a "before" and an "after" that are not in the statements (`TMirSection`, in `mir.synth` the list of operations `TSectionPlan`):

- **`main`**: `_SetArgs` with the two parameters, `_BlaiseInit`, `_UnwindInit`, the initialization of the platform layout, the `_init` of every unit in load order, the registration of the static variables of the generic instances, `_SetProgramTeardown`; then the statements; on exit `_RunProgramTeardown` and return 0. Upstream does not give `main` a frame for variables: everything is at module level. Here the temporaries live in the frame, but what the teardown must be able to release after a `Halt` stays where it is in upstream: the variable of a handler (`on E: …`, which the semantic analysis declares among the program's variables without marking it global) and the two words of a closure written in `main`.
- **`blaise_program_teardown`**: thread variables of the main thread, program variables in declaration order (including the hidden ones), static variables of classes, `_fini` of the units in reverse order, `_StaticSlotsRelease`. The list of releases is compared with that of upstream's body: if it differs the routine stays upstream's (as long as upstream acts as the oracle).
- **`<Unit>_init` / `<Unit>_fini`**: registrations, statements; statements, then the releases of the unit's variables (interface, then implementation), like `EmitUnitGlobalReleases`. Upstream does not put them in the unwind table: here too they stay out.
- **`_tvf_<variable>`**: what a thread does with its own copy when it ends: first nil, then the release (`EmitThreadVarFini`).

Along the way: a `for` counter that is a module variable (read and written in place at every step); the node of a thread variable of interface type is now armed on read as well (before, the order of the releases at thread end could differ).

**Measurement.** In the two suites and in the compiler no routine with `.type` remains upstream's, apart from those written in assembly: 670 and 887 built here. In the 117 test programs `main` remains upstream's in 5 (member of a global variable in forms not covered, `Write` of a `Float64`, a `for … in`).

**What the report did not see.** Upstream emits code outside the routines with `.type` as well: the `__DynElems_<n>` hooks (retain or release the elements of an array of records), the trampolines of the `itab_*` tables (three instructions: jump through the vtable), the `.Lunw_agg*` hooks that only the unwind records of upstream's routines point to, and the `<slot>_release` routines of the generic static variables. They are the next steps.

Test programs: `mainbody`, `threadfini`, `unitsect`. Full check chain green (117 programs).

## 75. Element hooks made on our own (17 December 2026)

When a dynamic array of records (or of fixed arrays) with reference-counted content is resized, the runtime calls a hook that retains or releases the elements. Upstream emits one per type, `__DynElems_<n>`, numbered in the order in which its backend meets the types, without `.type`: until now the lowering recovered the number by reading upstream's body.

Now the lowering asks for a hook for the **type** (`TMirEnv.OwnElemHook`) and the driver, once the routines are done, builds one for each type asked for, `__MirElems_<n>`, directly in the IR (`SynthElemHook`): a loop over the elements that, depending on the mode, takes a reference for each reference-counted word or releases it without zeroing it — the same path as upstream (`EmitManagedAddRefAt` / `EmitManagedReleaseAt` with `AZero` false). It is the first routine **added** to the module instead of replaced (`TAsmModule.AddRoutine`), and the first for which upstream's text is no longer of any use: its `__DynElems_*` stay in the file but no routine of ours names them.

Corrected along the way two details of the previous step, read from upstream's source: the teardown does not zero the words of a global aggregate after releasing them; the thread-end of an aggregate releases and then zeroes.

Test program: `elemhooks`. Full check chain green (118 programs).

## 76. Part 3 closed: release of the generic statics, and `main` almost everywhere (17 December 2026)

- **`<slot>_release`**: the routine that the runtime calls, after the end of every unit, for each static variable of a generic instance: the value released the way the end of the program releases it, then every byte set to zero so that a second call does nothing (`EmitGenStaticReleaseRoutines`). Built with the same plan of operations as the sections, plus the "zero" operation.
- **`Write`/`WriteLn` of a float** (`_SysWriteDouble`, `_SysWriteSingle`): it was missing, and `main` is where most writing happens.
- **`ClassName` of the object held by a module variable** (in `main`: `E.ClassName` in the handler).

**State of part 3.** All the code with `.type` that upstream invents is now built here: field cleanup, `main`, teardown, `_init`/`_fini`, `_tvf_*`, `<slot>_release`; the element hooks are ours under a name of ours. In the 120 test programs `main` remains upstream's in only one (`genrecs`: a `for … in` not covered). What remains upstream's, as code: the routines written in assembly (copied by decision); the `itab_*_ivt<n>` trampolines (three instructions each, named only by the `itab_*` tables, which are data: they go with part 4); the `.Lunw_agg*` hooks and the `__DynElems_*`, which no routine of ours names any more and which disappear when upstream's text is no longer copied (part 5).

Test programs: `genstatics`, `writefloats`. Full check chain green (120 programs).

## 77. Part 4, first step: the string literal pool (17 December 2026)

A string literal is an immortal block in `.rodata`: a 24-byte header (capacity, reference count −1, length), the bytes, a zero; the value points past the header. Until now the lowering searched upstream's text for the `__s<n>` label of the literal with that value, and refused the routine if upstream had not put it in the pool.

Now the module has a pool of its own (`TAsmModule.OwnString`): one `__ms<n>` label per value, the first time it is asked for, written after all of upstream's text in the same format. No routine of ours names `__s<n>` any more; the refusal "literal that upstream did not put in the pool" can no longer happen.

**How part 4 proceeds.** The strings could coexist with upstream's because they have labels of ours. The rest of the data cannot: global variables, `typeinfo_*`, `vtable_*`, `itab_*` have names that the runtime and the assembly routines know, and two definitions do not link. So: the data emitters are written one at a time and verified **by comparing their text with upstream's**, label by label; the actual swap happens all at once in part 5, when the module is written from scratch without calling upstream's generator. First milestone of the swap: the programs without units (`TObject` and the program's classes only).

Test program: `ownstrings`. Full check chain green (121 programs).

## 78. Part 4: the data of classes and interfaces, written from the declarations (17 December 2026)

New unit `mir.data.pas`: `TDataWriter` writes, from the declarations alone (AST and type descriptors), one block for each label of:

- name strings (`__cn_*`, including those of the published methods and of their signatures `__sig_*`);
- tables of the published methods (`methods_*`) and of the attributes (`attrs_*`, `methattrs_*`);
- type information (`typeinfo_*`: nine words for a class, one for an interface);
- virtual method tables (`vtable_*`);
- interface tables (`itab_*`), `impllist_*` lists, and the three `itab_*_ivt<n>` instructions that an entry names to reach a virtual method;

for the declared classes (units and program), for `TObject` and `TCustomAttribute`, for the instances of generic classes and interfaces (weak, once only per module).

**Verification by comparison.** `TAsmModule.DataBlock(label)` extracts from upstream's text the block of a label (section, alignment and visibility lines, label, indented lines). `--mir-report` compares every block written here with upstream's and summarizes: how many equal, how many different, how many upstream labels nobody writes here yet, how many blocks of ours upstream does not have. `--mir-data` lists the labels and shows the differences. New script `tests/data.sh`: all the test programs, the two suites and the compiler, and it demands zero different blocks and zero extra ones.

Result at the first comparison: 4856 equal blocks over the 121 programs, 2880 on the library suite, 8703 on the compiler suite, 1150 on the compiler; none different.

The swap (using our blocks in place of upstream's) does not happen here: since they are identical it would change nothing. It happens in part 5, when the module's text will no longer come from upstream.

## 79. Part 4: global variables and constants (17 December 2026)

`TDataWriter` now also writes:

- the variables declared by units and program (`.data`), with the initial value when they have one (records, arrays, sets, strings, scalars); the label is the name behind that of the unit, bare for the program and for the runtime units, `__pv_<name>` for a program variable that has the same name as one of its routines;
- the thread variables (`.tbss`, `.tdata` if initialized) and the `_tvn_<name>` node of those that hold references;
- the static variables of classes and records, and those of the generic instances (weak);
- the constants that occupy memory: constant arrays (of block, of routine including nested ones, of class and record) and the large sets.

A value that names a string asks a `TDataStrings` for the label: in the comparison it is upstream's pool; when the module is ours it will be ours.

Comparison (`tests/data.sh`): 124 programs (the 121 test programs, the two suites, the compiler), 19040 blocks equal to upstream's, none different. The upstream labels that nobody writes here belong to only four families, all its own: its string pool (`__s<n>`), the work areas of its frameless `main` (`_exc_frame_<n>`, `_pendrel_<n>`, `_jset_scratch_<n>`, `_sacall_<n>`) and its `__DynElems_<n>`. None is needed by the code generated from the IR.

Outside the routines and the labelled blocks, what remains in upstream's text is: the unwind table (already rewritten by us), the section directives, `.note.GNU-stack` and the `.blaise.imports` section.

## 80. Part 5, preparation: inventory of the routines, linkage, labels (17 December 2026)

To write the module without upstream's text we need to know, without looking at it, three things that until now were read from there. Now they are computed from the declarations and compared with the text:

- **which routines exist and what linkage they have.** For every routine the walk meets, `MirHave` states the symbol, the expected linkage (`.globl`, `.weak`, none) and whether it has a place in the unwind table. Rules: methods, generic instances and program routines have linkage; a routine in the implementation of a unit has it only if the interface declares its name; nested ones do not; `.weak` for the generic instances and for the units without a prefix (runtime), `.globl` otherwise; `_FieldCleanup_*`, `_init`/`_fini`, `main`, teardown, `_tvf_*` and `*_release` each have their own. Report lines: `extra` (expected, absent from the text), `headd` (different linkage).
- **the label of a variable.** `RuleLabel` gives it from the name and the unit (`__pv_` for the name clash with a program routine, the two halves `_obj`/`_itab` of an interface, the statics); `TAsmEnv.Checked` compares it with the one found in the text (`labeld`).
- **the table of an interface for a class**: `itab_<class>_<interface>` from the destination type (`TMirEnv.ItabFor`), instead of looking for the only `itab_` named by upstream's body.

In addition `main` decides the call to `_UnwindInit` from `GNoUnwindTables` and the one to `_LeakTrackerEnable` from the options, no longer from the text.

`tests/data.sh` now also requires: no routine with different linkage, none expected and absent, no different label. Over 124 programs: 35483 routines with the linkage upstream gives them, 8572 variable labels given by the rule as in the text; zero differences.

## 81. Part 5: the module written without upstream's generator (17 December 2026)

New option `--mir-own`. With it the driver **does not call upstream's backend**: neither `CreateCodeGen`, nor `AppendUnit`/`AppendProgram`/`Generate`. What remains of upstream, used as a library: lexer, parser, semantic analysis, unit loading, and the final assembling and linking step (parts 6 and 7).

How it is done:

- `TAsmModule.CreateOwn`: a module with no starting text. The routines are declared (`Declare`: symbol, linkage, place in the unwind table), then receive their body; the data are added in blocks (`AddData`); the imports with `AddImport`.
- the walk of the program runs twice: the first time it declares every routine (`MirDeclaring`), so a body can name a routine that comes later; the second time it does the bodies. It is the same walk as the comparison of §80, so the routines are by construction those that upstream would have written.
- the data are the blocks of `TDataWriter` (§77–§79), the strings the own pool (`__ms<n>`), the unwind table is written by `mir.unwind` with an anchor and an extent of its own (`.Lmir_text_lo`/`.Lmir_text_hi`), the `.blaise.imports` section comes from the `external` declarations with a library.
- the routines written in assembly (`assembler; nostackframe`) are the text of their `TAsmStmt`, copied as is.
- the labels of variables and interface tables come from the rules of §80, not from the text.

If a routine is refused by the lowering, `--mir-own` stops and names it: there is no longer an upstream body to fall back on. Declared limits: x86-64 only, no debug information (OPDF).

Checks:

- `tests/own.sh` (new): every test program built this way prints, allocates and frees like the upstream build (117 programs; 5 still have a refused routine, listed by name in the script, which fails if the list changes); the module contains no labels of upstream's backend; **the compiler built this way recompiles the compiler identical, byte for byte, to upstream's**.
- `tests/suite.sh --own`: the two upstream suites built this way report the same outcomes (library: OK 1210 tests, 12 ignored; compiler: 6369 tests, the same single failure).
- `tests/data.sh`: in addition, the assembly routines are copied the way upstream copies them (73 in the new test program `asmproc`, which uses `Sync.Atomics`); the imports section was compared by hand on three programs (equal).
- lowering: assignment to an interface and to a thread closure, static variables read and written by class name, static array as storage: `threadfini`, `output`, `genstatics` no longer have refused routines.

Full check chain green: 122 programs, compiler 4375 routines from the IR and 0 kept, suites and workloads as before.

## 82. Temporaries held until the end of the statement: upstream's rule, and zero refusals in the test programs (17 December 2026)

Building the programs in own mode left five refusals, two of which ("jump out of a statement that holds a record") were there on purpose: upstream leaks a reference and the IR could not reproduce it. Studying them brought out **three differences from upstream's behaviour already present in the delivered code**, which the tests did not cover. All three in the same direction: the IR released what upstream leaks.

### The rule (read in `blaise.codegen.native.x86_64.pas`)

A temporary read "through" an owned value (`Mk().Nome`, `Fa().Campo` of a record) is held in a `_pendrel_N` slot and released at the end of the statement (`FlushNativePendingReleases` in `EmitStmt`). For the condition of `if`, `while`, `repeat`:

- if `ExprMayDeferTransientBase(condition)` is true, the release happens before the jump (`EmitCondBranchFlushed`);
- otherwise — and the predicate is false for common forms such as `Length(Mk().Nome) > 1` — the release stays **at the textual end of the whole statement**. Consequences: a loop rewrites the slot on every iteration without releasing (it leaks one reference per iteration, except the last); `Break` reaches the end of the loop and releases; `Continue`, `Exit` and a jump out of an `if` do not reach it and leak.
- upstream's unwinding releases the slot only if the point of the error lies **in the text** between where the slot is written and where it is released. The body of a loop is written before the condition, so an error in the body leaks the temporary. And a `raise` statement (`UnwPendCloseAll`) closes all the open ranges, marking them as "nothing to release": if a `raise` is written in a branch of an `if` that holds a temporary, the unwinding never releases it, wherever the error occurs.
- for a field read from a record returned by a call (`EmitRecCallBufFieldReadCleanup`): the value is taken with a reference of its own, the record releases its fields at once, and that reference is the temporary described above.

### How it is reproduced

- `DeferHeld`/`EndDeferred` (`mir.lower.stmt`): they call the same predicate as upstream (it is exported by `blaise.codegen`) and, when it is false, leave the temporaries of the condition until the final block of the statement; `FHeldBase` prevents the inner statements from releasing them.
- the slot of the temporaries is in the unwind table (always active). Where upstream's unwinding would not release, the value lives in a slot that the table does not list (`NewPlainHold`, zeroed on entry with `TMirBuilder.ClearAtEntry`): for a loop it moves there as soon as the condition is known; for an `if` with a `raise` written in its branches (`HoldsLost`) it is born there.
- `AbandonHeld` empties the slots without releasing at `Exit`, `Break`, `Continue`.
- the read of a field from a returned record follows upstream's sequence; with that the old refusal on jumps no longer triggers for this form.

### The other two differences found

- `Chiamata().CampoStringa[i]`: upstream never releases the returned object. Now neither does the IR.
- `(S + 'z')[F()]` (index with a call, string made in place): upstream does not release the string. Now neither does the IR (before, the routine was refused).

### Other branches

- `for X in Lista` with an enumerator that returns a `Pointer` and an object variable (`TObjectList`): direct write, without counting the reference, like upstream;
- `for-in` in the program body into a module record variable, with the enumerator in `__forin_N`;
- character of a string field with an index that calls (`Obj.Testo[Obj.Next()]`): the string is read before the index and not retained, like upstream;
- a temporary slot of dynamic array type is no longer reused as an object slot (the unwind table records one type per slot).

### Verification

New programs: `holdends` (18 cases with objects: loops, jumps, exceptions in the branches, `raise` written before/after/elsewhere), `holdrecs` (the same with records), `forinobj`, `charcalls`. Each case was first measured on upstream (allocations and releases) and the IR gives the same numbers, leaks included. `tests/own.sh`: all the test programs build without upstream's generator, no routine refused.

### Open difference, not corrected

When a **runtime routine raises an exception** while the caller passes it a temporary string (`StrToInt(F())`, `WriteFile(Percorso, F())`), upstream leaks the string and the IR releases it through the unwind table. In `EmitBuiltinStrCall2` only the first argument has an unwind range; in `EmitBuiltinStrCall1` none. Measured: `WriteFile('/inesistente/f', F())` 12 allocations / 9 releases in upstream, 12 / 10 with the IR; the same gap of one for `StrToInt(F())`. It also shows in the compiler: compiling to a non-writable path, the one built from the IR frees one more large block (491 against 490). Aligning it needs an inventory of upstream's emitters of the runtime functions (about ten places): to be done as an increment of its own. Until then the IR, **only on these error paths**, leaks less than upstream.

## 83. Part 6: the x86-64 encoder and the own object writer (17 December 2026)

Two new units, which use nothing of upstream's backend:

- `mir.encode.x86_64` — the assembler: from the text of the module (AT&T syntax: what the IR emitter, the data writer and the library's assembly routines write) to an object. Mnemonic table (169 names in 24 families), operand reading, data directives, labels and references.
- `mir.obj` — the object: sections, symbols, relocations, and the relocatable ELF file that contains them.

Choices:

- **a single pass.** No instruction changes size (jumps and calls always have the 32-bit displacement, as in upstream), so it is enough to note every reference to a label and fix it up at the end: within the same section the displacement is written in place, otherwise a relocation is left for the linker. Upstream makes two passes over the whole text.
- **same encoding as upstream, verified and not assumed.** For every form: the same choice between short and long immediate, the same prefixes, the same order of symbols and relocations, the same file layout. This makes the comparison as strict as possible: the two object files must be **the same bytes**.
- **what is not known is an error with the line number**, never an attempted encoding. Where upstream's assembler silently accepts something dubious (an extra operand ignored, a missing number read as zero, `imulq $n, %a, %b` encoded as if the two registers were the same) this one refuses.

New driver options: `--mir-check-asm` (assembles the module with both assemblers and fails if the objects differ, leaving them on disk) and `--mir-assemble <file.s>` (the same for any text).

Note: `asm` is a reserved word and cannot appear in the name of a unit; hence `mir.encode`.

### Verification (`tests/encode.sh`, new)

Object identical byte for byte to that of upstream's assembler for:

- the 126 test programs, module written without upstream's generator;
- the compiler: 15.2 MB of object with the own module, 12.2 MB with upstream's text (which uses forms different from ours);
- the standard library tests (11.1 MB; they bring in the vector routines, AES, CRC-32C, `pclmulqdq`);
- the compiler tests (33.4 MB with the own module, 27.7 MB with upstream's text) — measured by hand, not in the script because of the duration;
- a text written on purpose with 70 instruction forms (high registers, low bytes `sil`/`dil`, index and scale, TLS, `lock`, mnemonics without suffix, indirect jumps) and all the data directives.

Nine wrong texts are refused with the expected message.

At the first comparison the three programs tried were already identical; the only later additions were `.float` and the instructions of the cryptographic routines.

### What remains of upstream in the `--mir-own` path

The module's object is still written, in the normal path, by upstream's assembler (now proven equivalent); the linking and the runtime objects are upstream's. They are part 7.

## 84. Part 7a: the own linker (17 December 2026)

New unit: `mir.link.elf` (about 900 lines). From relocatable objects (the module's and the runtime's) to an ELF executable that stands on its own: fixed address (`0x400000`), no dynamic loader, no C library. It is the case upstream calls "static" and it is its default for a program that does not link C libraries.

What it does, in order:

1. reads each object (section headers, symbols, relocations);
2. merges the sections of the same name in the order of the objects, respecting the alignment of each contribution;
3. lays out the sections: code and read-only data in a first stretch together with the headers, then on a new page the written data, the image of the thread data (`.tdata`, `.tbss`) and the zero data;
4. builds the table of global symbols (the first strong definition, or the first weak one if there is no strong one) and adds those the linker provides (`_end`, `__bss_start`, and `__start_X`/`__stop_X` for every section whose name is valid as an identifier: the unwind tables are found this way);
5. applies the relocations (PC-relative, absolute 32- and 64-bit, offset from the thread pointer);
6. writes the file: headers, sections, symbol table for the tools, section headers.

The layout is that of upstream's linker (`blaise.linker.elf`, static mode), read before writing: so the comparison is again **byte for byte**, on the same input objects.

New driver options: `--mir-check-link` (links with upstream's linker as well and fails if the two executables differ, leaving them on disk), `--mir-link <program> <object>...` (the same for any objects), and `--mir-assemble <file.s> <file.o>` which can now also write the object.

With `--mir-own` the program is now linked here. Left to upstream's linker, with an explicit message, are the programs that cannot stand on their own: those that link a C library (`{$linklib}`), those that ask for a symbol the runtime does not define, and the `--debug` mode (which upstream links dynamically). Dynamic linking is part 7d.

At the first comparison the executable of `shapes` (422,248 bytes) was already identical to upstream's.

## 85. Part 7b: the runtime compiled by blaise-mir (17 December 2026)

Every program is linked with about twenty runtime units (`runtime.*`, `rtl.platform.*`: memory, strings, exceptions, reference counting, system calls, entry point). Until now the objects of these units were produced by upstream's binary, invoked by us. Now blaise-mir produces them: own lowering, emitter, assembler and object writer.

### The "one unit" mode (`--mir-unit`)

The source is a unit; its object is written and nothing is linked. The unit is reached as the only unit of an empty program, so the analysis is exactly the one the units of a program receive; then **only what is its own** is written: its routines, its data, its start and its end. The units it uses are objects in their own right and meet at link time: their data are laid out only to know their labels, without writing them and without putting their strings in the pool. Not written are `main`, the program teardown and the tables of `TObject` and `TCustomAttribute`, which belong to the program.

Upstream's mechanism for separate compilation (`.bif` interfaces embedded in the objects, unit cache) is not used: the dependencies are always re-read from source. For the runtime, about twenty small units, it costs less than a second in all.

### The object cache

`OwnRuntime` in the driver: the list of units is upstream's (`BuildRTLUnitList`, used as a library), the objects live in `<compiler directory>/rtl/mir/<target>-<identity>-<fingerprint of the sources>/`, separate from upstream's, which the other modes keep using. An object older than the compiler or than the sources is rebuilt. Each object is built in a per-process directory and moved to its place whole, so several compilers in parallel never read a half-written file.

### What was missing

- **Lowering**, three forms that appear only in the runtime (12 routines refused out of about 700):
  - a string returned by a call, or just built, taken as a bare address (`Pointer(F())`): upstream never releases it, and neither do we;
  - the address of a thread variable and that of a string variable of the frame (`@Result`);
  - `Inc`/`Dec` of a thread variable.
- **Encoder**: `endbr64` and the AVX2 instructions of the UTF-8 routine (two- and three-byte VEX prefix, `ymm` registers), 16 mnemonics.
- **A wrong rule**: the start of a unit (`<unit>_init`) is always a strong symbol; we were writing it weak for the units with undecorated names. It had never shown up because no test program compiles a runtime unit inside itself.

### Verification

`tests/link.sh` (new):

- 128 test programs linked here with the runtime compiled here: the linker writes the same bytes as upstream's from the same objects, and the programs print what the upstream builds print;
- the runtime objects (25) define the same global symbols as upstream's, with the same binding, and need nothing more;
- the compiler, generated, assembled and linked here on the runtime compiled here (7,825,000 bytes), recompiles the upstream compiler identical byte for byte;
- hand-written objects (thread data, sections with no bytes, weak and strong definition of the same name in both orders, section bounds given by the linker) link the way upstream links them; an undefined symbol, a missing entry point and a file that is not an object are refused.

`tests/encode.sh` in addition: the 27 runtime units for Linux, each written here on its own, have an object identical to that of upstream's assembler; 86 forms in the test text (AVX included); 10 texts refused.

Two new programs in `tests/check.sh`: `threadplaces`, `strpointers` (same output and same heap counts as upstream).

Differences observed and left: our runtime objects do not reference `_DivByZero` and `_OrdAt` where upstream's do (the IR does not call the check when the divisor is a non-zero constant, and reads the character of a string in place), as already in the modules of the programs.

A trap of the test, not of the product: the upstream reference builds launched in parallel in the same directory disturb one another (incremental compilation writes the units' objects there); they must be done with `--no-incremental`, as in the other scripts.

### What remains of upstream in the `--mir-own` path

For a program that stands on its own on Linux x86-64: lexical and syntactic analysis, semantic analysis, unit loading, and the **sources** of the runtime and of the standard library. No code, no data, no object and no linking come from upstream.

Still outside, and still going to upstream's linker and objects: the programs that link C libraries (dynamic linking, part 7d) and the debug information.

## 86. Part 8: blaise-mir compiles itself (17 December 2026)

No change to the code: with the own linker and runtime (§84, §85) self-compilation succeeded at the first attempt.

`target/blaise-mir` (built by the upstream compiler) compiles `BlaiseMir.pas` with `--mir-own`; the result, the second generation, compiles `BlaiseMir.pas` again; the third generation is **the same file** as the second (9,425,288 bytes), and so is the fourth. From that point no upstream binary is necessary: the compiler regenerates itself, starting from the sources (its own, and upstream's for analysis, runtime and standard library).

### Verification (`tests/selfhost.sh`, new)

With `$BLAISE_MIR_UPSTREAM` pointing at nothing:

- second and third generation identical byte for byte;
- the 25 runtime objects compiled by the self-built compiler are the same bytes as those compiled by `target/blaise-mir`;
- the 128 test programs built by the self-built compiler are the same executables that `target/blaise-mir` builds;
- the upstream compiler built by the self-built compiler recompiles itself identical to the upstream binary.

The self-built compiler is larger than the one built by upstream (9.4 MB against 8.4 MB): it is the IR's code, which today is longer than upstream's, as already measured for the modules of the programs.

### State of level B

For a program that stands on its own on Linux x86-64, the compiler included, upstream generates neither code nor data, does not assemble and does not link; what remains of upstream, used as a library and never modified, is lexer, parser, semantic analysis, unit loading, and the sources of runtime and standard library. Upstream remains the oracle of the tests.

Dynamic linking is missing (programs that link C libraries, `--debug` mode): part 7d.

## 87. Part 7d: own dynamic linking (17 December 2026)

A program that links C libraries, or that uses a C symbol the runtime does not define, or built with `--dynamic`, no longer goes through upstream's linker: `mir.link.elf` also writes the executable that the loader completes (PIE, base zero), byte for byte what upstream's linker writes from the same objects.

### What is there

- `TMirLinker.SetDynamic`, `NeedLibrary`. The layout follows upstream's `LayoutDynamic`: headers (11 program headers), `.interp`, `.hash` (System V table, one bucket per imported symbol), `.dynsym`, `.dynstr`, `.rela.dyn` (space reserved for every absolute 64-bit relocation), `.rela.plt`, read-only data; code and `.plt`; `.init_array`, `.fini_array`, `.dynamic`, `.got` (protected after loading: everything is bound at load time, `DF_BIND_NOW`); writable data, thread image, zeroed data.
- Every non-weak symbol that no object defines becomes a library routine with its stub in the `.plt`; every absolute address written in the data is listed as `R_X86_64_RELATIVE`.
- `mir.link.libs` (new): from the short name of the library (`m`, `pthread`) to the name the loader must look for, read from the `DT_SONAME` of the file found in the search directories (`--lib-path`, `LD_LIBRARY_PATH`, `LIBRARY_PATH`, the system ones), following linker scripts; if the file is not there the expected name applies, as in upstream.
- `LinkHere` follows upstream's policy: static if it can; dynamic if the program links libraries (with the same note as upstream on stderr), if unresolved C symbols remain (second attempt, with the note), or with `--dynamic`. The runtime of the dynamic profile (`runtime.start.linux`, `runtime.errno.linux`, ...) is compiled by blaise-mir like the static one, in a cache directory of its own.
- New driver options: `--static`, `--dynamic`, `--lib-path` / `-Fl`.

Left to upstream, which reports them: `--static` on a program that links libraries, and a compiler symbol (`typeinfo_`, `vtable_`, ...) that nobody defines.

### Not done

- Relocations through the GOT (`GOTPCREL`): neither the IR's code nor the runtime use them; an object that contains them is refused.
- The symbols exported to the loader (`CrtExports`): they are needed only on FreeBSD.
- blaise-mir does not have the `--debug` mode (OPDF debug information, leak report): it is outside this increment.

### Verification (`tests/link.sh`)

- the 128 programs linked a second time with `--dynamic`: image identical to that of upstream's linker, same output as the upstream builds;
- two programs that link the C library (by bare name, and naming `c` and `m`): image identical, same output, same note, same libraries requested from the loader as the upstream build; `--static` on one of the two is refused;
- the standard library tests (they link `dl` and `pthread`): image identical, 6,706,288 bytes, and they pass (1210 tests);
- the runtime objects, now 27 (the two profiles), define what upstream's define;
- `tests/selfhost.sh`: the 44 runtime objects in the two profiles (25 + 19) and a program linked for the loader are the same bytes from the self-built compiler and from `target/blaise-mir`.

With this, on Linux x86-64 no test program goes through upstream's generator, assembler, linker or objects any more.

## 88. The debugger: plan (17 December 2026)

Level B left one thing to upstream: a program built with `--mir-own` could not be debugged, and `--debug-opdf` was refused there. The plan, in seven steps:

1. The assembler and the linker carry the `.opdf` section.
2. Lines and routine extents in `--mir-own` mode: breakpoints, stepping, the call stack.
3. Local variables and parameters: position, type, value or address, open arrays with their `High`.
4. Nested routines, closures, `Self`, `Result`, generic instances.
5. Globals, types and constants.
6. The leak report (`--debug`).
7. Tests, this log, the status pages.

Two choices: upstream's OPDF writer (`uDebugOPDF`) is used as a library, fed with debug facts gathered here, instead of writing a second writer; and the leak report comes last. The criterion was: the same `pdr` commands on upstream's build and on ours print the same, addresses aside, and the section holds the same records, offsets aside.

## 89. The debugger: steps 1 to 5 (17 December 2026)

### Step 1 was already there

The assembler writes upstream's OPDF text to the same bytes as upstream's, and the linker links it to the same image; an absolute address in `.opdf` is treated like any other.

### Lines and extents

`--mir-own --debug-opdf` creates a `TDbgFacts`. For each routine the driver calls `BeginFunc`, gives it the source file of its unit, an end label (`OwnText` writes it after the routine) and one line record for each marker the emitter wrote. The IR instruction `line` now carries the column above the line (`line + column * 10,000,000`): upstream's records have both. Of the routines made up here only `main` is described, as upstream describes `main` and not a unit's initialisation. After `callq _Raise…` the emitter writes a `nop` when lines are marked: the address the call would return to is what `pdr` reports as the place of the raise, and it must not be the next statement's first.

A property write that the semantic pass turned into its setter's call was marked twice, once for the statement and once for the call: the second is now silent.

### Variables

`TMirFunction.DebugVars` lists, when asked for (`TAsmEnv.WantVars`), every variable of the source: name as written, type, the register or the slot that holds it, whether what is held is its address, the parameter flags, and for an open array the register of its last index. `TLowering.TellVars` fills it at the end of the lowering, in upstream's order: what is reached outside the routine, `Self`, the parameters, `Result`, the locals. `mir.homes` gives each listed register a cell of its own; the emitter reports each offset (`PlaceDebugVars`); the driver turns the list into `TDbgVar`s. With `--debug-opdf` nothing is promoted to a machine register and `MirDropDeadCopies` is skipped, so that a variable shows its first value from the routine's first line, as upstream's does.

A routine that shares variables with its closures keeps, when variables are asked for, the address of each shared variable in a frame slot (`d.name`), stored when the environment is made: upstream has such a slot and describes the variable through it.

### The order of the routines

`pdr` finds the line of an address by taking the nearest line record at or below it. At a breakpoint on a routine's name the address is the routine's first instruction, which is on no statement, so the answer is the last line of whatever precedes the routine in memory. In upstream's module that is a routine of the same file, and stepping from there works; in ours it was often a line of another unit, and `next` found nothing to step to. A line record on the routine's first instruction was tried and withdrawn: a breakpoint on the first line then stops before the frame exists, and every variable reads as garbage.

So the module now has upstream's order: `MirBlock` walks a block's methods and its other routines separately (methods, instances of generic types, then the rest), `MirRoutine` declares a routine after the routines nested in it, and the cleanups (`MirCleanup`) wait in `MirLater` until the program's body is written. This holds with or without `--debug-opdf`.

### The symbol table during code generation

Upstream's backend sets `TSymbolTable.InCodegen` when it starts writing code and leaves it set; a lookup then finds the classes of a unit's implementation section. In hybrid mode it was therefore already set when blaise-mir's walk ran; in `--mir-own` mode it was not, and upstream's OPDF writer, which names a class's vtable by the unit the table gives for it, wrote `vtable_TPlistReader` for `vtable_blaise_entitlements_TPlistReader`: the compiler did not link with `--debug-opdf`. The driver now sets the flag before its walk, as upstream's backend does.

### Where the criterion was not kept

The plan asked for the same records and the same sessions as upstream's. In nine cases upstream's description of a variable is wrong or missing, and blaise-mir describes the variable instead of reproducing it; they are listed, each with an example, in [DEBUGGER.md](DEBUGGER.md). This was decided during the work and confirmed afterwards by the project's owner ("keep the corrections for now"); it can be reversed case by case. The test compares the records with those cases accepted and leaves 26 of the 128 sessions out, each with its reason.

### Verification (`tests/debug.sh`)

- 128 programs built with `--mir-own --debug-opdf`: the image is the one upstream's linker writes; the routines are in upstream's order; the records are upstream's but for the listed cases (the variables of routines written in assembly, in `asmproc`, are not compared);
- 102 sessions of `pdr` print what they print for upstream's builds;
- the Blaise compiler built this way: 4376 routines in upstream's order, upstream's records plus three types, and a session inside `TLexer.Next` that differs only in `Result` (case 1).

### Not done

Step 6, the leak report (§90). In hybrid mode the variables of the replaced routines are still not described.

## 90. The debugger: step 6, the leak report (17 December 2026)

Upstream's `--debug` turns on the runtime's leak tracker: `main` calls `_LeakTrackerEnable`, every constructor call site tells the tracker the new object (`_LeakTrackerRegister(object, class name, unit name, line)`, right after the allocation and its first reference), and the runtime itself tracks strings and dynamic arrays from their first reference to their release. At exit, through libc's `__cxa_atexit`, the survivors are listed.

### What was added

- the driver takes `--debug` (`Opts.DebugMode`); the call of `_LeakTrackerEnable` in `main` was already there;
- `TMirEnv.TrackLeaks` and `LeakUnit`; `LowerConstruct` takes the line of the expression and, after the allocation's retain, calls `_LeakTrackerRegister` with `[typeinfo_<Class> + 16]`, the pooled literal of the unit's name and the line: the four arguments upstream's backend passes. The unit is the one being lowered; for the methods of a generic record instance it is the unit that declares the record (`DefUnitName`), as in upstream's `LeakSiteUnit`;
- `LinkHere` no longer leaves a `--debug` link to upstream's linker: it links for the loader, with upstream's note, unless `--static` or `--dynamic` says otherwise.

### Strings the tracker would have seen here only

The first run over the test programs gave 125 equal reports and three with one or two strings more (`chars`, `globalrecv`, `strpointers`). The cause is the IR's own convention for a string the runtime has just made: `FreshString` takes the first reference at once, where upstream's code uses the string uncounted. Where the string is then released, nothing shows. But in four places upstream never frees it (§45–§48: `UpCase`, `PChar` and `Pointer` of such a string, and its subscript by an index that calls), and the IR, to free the same blocks, does not free it either. The tracker notes a string when its count goes from 0 to 1: upstream's lost string is invisible to it, ours was listed.

`TLowerBase.LoseFresh` is called at those four places: in a build that tracks leaks, and only for a string that is fresh and owned, it calls the runtime's `_LeakTrackString(S, 0)`, which removes the string from the tracker. The code differs from upstream's by that call; the report does not. This is listed in [DEBUGGER.md](DEBUGGER.md#the-leak-report).

### Verification (`tests/leak.sh`)

- 129 programs (the 128 and `tests/leak/leaks.pas`, which leaks two cycles on purpose) built with `--debug` in `--mir-own` mode, in hybrid mode and by upstream: the same lines, the same exit code; 10 of them print a report; each `--mir-own` image is the one upstream's linker writes;
- the compiler built with `--debug` here and by upstream: after compiling a program both write the same executable and list the same 118 leaks.

Lines are compared sorted, because the report's order follows the addresses and a dynamically linked program gets new ones at every run; upstream's own report is not stable either (three orders in six runs of one program).

### Not done

Variables in hybrid-mode debug builds.

## 91. A program from outside, and `case` over a string (17 December 2026)

Until now every program built with `--mir-own` was either upstream's (the compiler, the standard library and its tests) or written here. [pascalscript](https://github.com/francescotinti/pascal-server-pages) (the `pascalscript` submodule) was used as a compile test: the first program not written for this purpose.

### Where it stood

In hybrid mode (`--mir`) it builds. In `--mir-own` mode it does not: 65 routines use forms the lowering refuses, for eight reasons.

| Reason | Routines |
|---|---|
| `case` over a string | 46 |
| interface parameter that may be passed on the stack | 6 |
| record assigned from a call that does not return one | 4 |
| `raise` of a value read through a temporary | 4 |
| array of a field of a call's result | 2 |
| element write to a field of a kind not covered | 1 |
| call through a metaclass | 1 |
| argument to `Create` converted to an interface | 1 |

A refused routine names its first reason only, so more may appear behind these. The plan: cover them one at a time, each with a test program of its own, then build it again with `--mir-own`.

### `case` over a string

Upstream evaluates the selector once and keeps the pointer in a register; each label is compared with `_StringEquals(selector, label)`, in order, a branch's labels one after the other; no reference is taken on the selector. `LowerCaseStmt` now does the same, sharing the dispatch with the ordinal form.

A selector that a call or a concatenation makes is never given back by upstream: the block is leaked each time the statement runs (measured on `tests/programs/casestr.pas`: 34 blocks allocated, 20 freed, in both builds). The IR reproduces it, as it does for `UpCase` and `PChar` (§45–§48), and in a `--debug` build `LoseFresh` keeps the report equal to upstream's (§90). It is listed among upstream's defects in [UPSTREAM.md](UPSTREAM.md). Whether blaise-mir should go on reproducing upstream's leaks is a step of its own, after the eight reasons, because the heap-count checks compare for equality today.

### Verification

`casestr.pas`: same output, same heap counts and same leak report in the three builds. Full chain green, with 129 programs.

## 92. The compile test builds on its own (17 December 2026)

The seven reasons left after §91, each with a test program of its own in `tests/programs/`. No further reason appeared behind them: the compile test of §91 now builds with `--mir-own`, with no routine refused.

### Interfaces as parameters and arguments (`intfargs.pas`)

- **A parameter's two words and the six registers.** The callee's check counted a receiver and a result buffer as always present and refused an interface in fourth place. It now counts what the routine has: a receiver, the address of a result that comes through a buffer, the parameters before it; the two words must both find a register.
- **`nil`** goes as two zero words.
- **An object where an interface is wanted** goes as the object and the table of its declared class for that interface (`itab_<Class>_<Intf>`), lent: upstream takes no reference. An object a call made for the occasion (`Page(..., TDisk.Create())`) is released when the call returns, like any owned argument.

### A record result through a receiver that is a call (`recvrec.pas`)

`Result := Need().Get(Name)`: the place the record is to come back in was taken by the first call lowered, which is the receiver's, and that call does not return a record. `LowerMemberCall` now keeps the place aside while it lowers the receiver. Upstream gives up what the place held and clears it before evaluating anything of the call, the receiver included; when the receiver runs code the place is therefore cleared first here too.

### `raise` with a temporary held (`raisetmp.pas`)

In `raise E.Create(M.Params[I].Name)` the object `M.Params[I]` returns is kept until the statement ends. A raise never reaches its statement's end, and upstream closes at the raise every stretch in which its unwinder would release such a temporary (§ on `HoldsLost`): the object is never released. Measured: 22 blocks allocated, 11 freed, in both builds. The IR empties the temporary's slot before `_Raise`, so that neither the unwinder nor anyone else releases it. Listed in [UPSTREAM.md](UPSTREAM.md).

### An array that is a field of the object a call returned (`arrcall.pas`)

- **Read** (`Pick(I).Fields[S]`, `Length(Fresh().Nums)`, `SetLength(List[I].Fields, 0)`): the object is kept to the statement's end, as upstream keeps it, and the array is read where it is. Only when the index runs no code: the order of the two calls is not yet verified otherwise.
- **Write** (`Pick(I).Fields[S] := V`): upstream calls for the object once, first, then the index and its check, the value, and the array read again from the same object and checked again. `StoreElement` does the same; dynamic arrays only.

One mistake found on the way: after the object was held, the flag saying "the last call's result is owned" was still set, and the element's address was then held and released as if it were an object, corrupting the record it pointed at. The test program caught it (a field read back as 4294967294).

### A constructor through a module-level class reference (`metaglob.pas`)

`Chosen.Create()` where `Chosen` is a variable of the unit: the class is read from the variable's address; the rest was there for local variables and fields.

### Verification

Each of the five programs: same output and same heap counts as upstream's build, in `--mir-own` and in hybrid mode. Full chain green with 134 programs. Three of the five return a record through a buffer, so their `pdr` sessions show `Result` by its type where upstream shows an address (the first of the differences listed in [DEBUGGER.md](DEBUGGER.md)): they join the sessions left out for that reason, now 29 of 134.

## 93. blaise-mir frees what upstream leaks (17 December 2026)

From the first increment the rule was that the IR does what upstream's code does, leaks included: the heap counts of the two builds were compared for equality, and a block freed here and not there would have failed the check. The rule was right while the lowering was being written, because it caught every reference handled differently. It is wrong as a property of the compiler: a program built by blaise-mir leaked for no reason of its own. A server that runs `case F() of` or `while Next().More do` on every request grows without bound.

So the rule changes: **same output, same allocations, and no fewer frees**; where the frees are more, the program and the number are declared.

### The forms

| Form | What upstream does | What the IR does now |
|---|---|---|
| a temporary read in a condition (`while Make().N > I do`, `until F().Done`, `if G().Name = S then`) | releases it where the statement ends in the text, but for a few shapes of condition: a loop's next turn overwrites it, a jump out or a `raise` in an arm loses it | releases it as soon as the condition's value is known |
| `UpCase(F())` | never releases the string | releases it once the character is read |
| `PChar(F())` | never releases the string | keeps it to the end of the statement, then releases it |
| `(S + T)[F()]` | never releases the string | keeps it to the end of the statement, then releases it |
| `case F() of` over a string | never releases the selector | releases it at the start of the branch chosen (or of `else`) |
| `raise E.Create(Make().Name)` | never releases what `Make` returned | releases it once the exception object exists, before it is sent |

The first row is the heavy one and had not been written down as a leak before: in `condheld.pas` upstream leaks 26 of 58 blocks, one object and its string for every turn of three small loops. It had been reproduced with a good deal of machinery: a second kind of slot the unwinder does not know, a base index marking which temporaries belong to enclosing statements, a pass telling whether an arm contains a `raise`. All of it is gone (`DeferHeld`, `EndDeferred`, `HoldsLost`, `AbandonHeld`, the plain slots): some 180 lines less in the lowering, and one rule in their place — a condition's temporaries end with the condition.

### What is still reproduced

`Pointer(F())`, for a string or an object. The cast leaves the program with a raw address and nothing else; upstream never releases the value, so the address stays good for ever. Releasing at the statement's end is what the other casts now do, but here it could break a program that keeps the pointer (a list of raw pointers to objects is the obvious case). Left as it is, and written down in [UPSTREAM.md](UPSTREAM.md#leaks-what-blaise-mir-does) as an open question rather than decided here.

A `Break`, `Continue`, `Exit` or `raise` written while a record a call returned is still held is refused by the lowering, as before: in hybrid mode the routine keeps upstream's body and its leak, in `--mir-own` mode the build stops. No program met so far has it outside a condition, and in a condition it is now covered (`recjump.pas`).

### The checks

- `tests/heap-differences.txt`: the programs in which blaise-mir frees more, each with the number of blocks and the form. Twelve of 137.
- `tests/heapsame.sh`: the comparison `check.sh` and `own.sh` now use: upstream's counts, plus the declared frees, must be ours exactly. A program not listed must still match exactly, so a new difference fails until it is understood and declared.
- The compiler built through the IR, compiling one program: as many allocations, and no fewer frees.
- `tests/leak.sh`: for the declared programs the `--debug` report may lack lines of upstream's and must have no line of its own; for the rest, and for everything outside the report, equality as before. The compiler's own report has the same 118 lines either way: its leaks are in its source, not in the forms above.
- One test program printed from a destructor that upstream never runs (`raisetmp.pas`): the destructor was taken out, since the output of the two builds can no longer agree on it; the heap count covers the release.

### Verification

Three new test programs (`condheld.pas`, `recjump.pas`, `subidx.pas`), each measured against upstream's build before and after. The compile test of §91 was built again with `--mir-own` and passes its own checks. Full chain green with 137 programs.

## 94. Four more programs from outside: two miscompilations (17 December 2026)

Four projects written in Blaise by others or for other purposes were built with blaise-mir: a build tool, a database library, a UI toolkit with its examples and a code editor built on it. Each was built by its own build tool with upstream's compiler behind a wrapper that recorded every compiler invocation (65 of them: libraries, programs, test runners); the same invocations were then repeated with `--mir-own` and with `--mir`, and each project's test runners were run built both ways.

### What the hybrid build showed

63 of 65 build in hybrid mode; the other two stop at "an implementation-use cycle between units is not handled yet". Of 23 test runners, 21 reported what upstream's build reports at the first run. Two did not, and both were mistakes of the lowering:

- **A `const` record parameter was not copied.** A routine works on its own copy of a record it takes by value or `const`; the lowering copied the by-value one and, when the record holds strings or objects, used the caller's own for `const`. With `History.Back(L, L)` — the same variable `const` and `out` — the assignment to the `out` parameter changed the `const` one under the routine's feet, and a wrong location went into the list. Now copied, with references of its own. Upstream's copy takes none ([UPSTREAM.md](UPSTREAM.md)). Test: `constrec.pas`.
- **A nested function returning a record, called with the wrong argument order.** A routine declared inside another receives the places of the parent's variables it uses ahead of its parameters. When it also returns a record through a buffer, upstream passes the places first and the buffer after them; the calls here did the same, but the routine itself expected the buffer first. Every such function wrote its result over its parent's variable and read `Self` from the buffer: a crash at the first use. No test program had a nested function that both captured a variable and returned a record or an interface. Test: `nestrec.pas`.

With the two corrected all 23 test runners report what upstream's builds report (two of them fail the same way in both: they need a display server).

### A report that did not end

`--mir-report` in hybrid mode compares each block of data with upstream's. The block was put together with one string concatenation per line; a program that embeds a font or an image has blocks of hundreds of thousands of lines, and the comparison ran for a quarter of an hour without ending. Joined in a buffer now: 35 seconds for the same program.

### What the independent build showed

Only the database library builds with `--mir-own`. In the other three about 2,200 routines of 14,800 use forms the lowering refuses; the largest groups are a record of floats returned in registers (`TRectF`, `TPointF`, `TColor`, `TSizeF`: about 750 routines), a routine whose locals a closure captures (about 200), user-defined operators (about 100), arithmetic on floats in forms not covered, arguments of an interface call of kinds not covered, and the unit cycle above. Not covered in this increment.

## 95. Units that use each other (18 December 2026)

First step of the plan that follows §94. The build tool among the four projects did not build in either mode: the driver stopped at "an implementation-use cycle between units is not handled yet". One unit's implementation uses a second unit whose interface uses the first; the loader lists the second before the first, and no order lets each be analysed whole.

Upstream's driver handles it by phases (`Blaise.pas`, `AnalyseUnitsInPhases`): the interface of a unit as soon as the units its interface uses have had theirs analysed, its implementation as soon as the units its implementation uses have; each analysed interface is known to the others through a stub until all are done, and the real interfaces are exported at the end in the order they were analysed. The routine is in upstream's program file, not in a unit, so it cannot be called: the part a program needs is repeated in `BlaiseMir.pas` (no top-level unit, no interface files written, no prebuilt objects). Nothing changes for a list of units with no cycle, which is still analysed one whole unit at a time.

Code generation needed nothing: units are still appended in the loader's order.

- Test: `tests/units/` (two units and a program), built by upstream, with `--mir` and with `--mir-own`; `own.sh` compares what the three print. With the previous driver the build stops at the message above.
- The build tool: builds in hybrid mode, and its 637 tests report the same built by upstream and built here. In `--mir-own` mode 9 routines of the program and 33 of its tests are refused, for four reasons: `SetCurrentDir`, a `for-in` not covered, `Assigned` of a call's result, assignment to a `const` parameter.

## 96. Records in registers, 32-bit float arithmetic, operators (18 December 2026)

Second step of the plan. With the four projects built in `--mir-own` mode, 2,200 routines were refused; the largest group, about 770, returned a small record in registers: a colour of four bytes, a point of two 32-bit floats, a rectangle of four.

**A record returned in registers.** The lowering had the two all-integer shapes that fill their registers (8 bytes in `%rax`, 16 in `%rax:%rdx`). Upstream's backend has six classes (`RecretClassify`, `EmitRecordReturnEpilogue`, `EmitRecordRegReturnCapture`), and they are all here now:

| class | record | where |
|---|---|---|
| `rcInt1` | integers, 1, 2, 4 or 8 bytes | `%rax`, a narrower one widened with zeros |
| `rcSSE1` | floats, 4 or 8 bytes | `%xmm0` |
| `rcInt2` | integers, 16 bytes | `%rax`, `%rdx` |
| `rcSSE2` | floats, 16 bytes | `%xmm0`, `%xmm1` |
| `rcIntSSE` | integers then floats, 16 bytes | `%rax`, `%xmm0` |
| `rcSSEInt` | floats then integers, 16 bytes | `%xmm0`, `%rax` |

A two-word record of 9 to 15 bytes is still refused: upstream moves sixteen bytes whatever the size, and what it writes past the record has not been looked at.

In the IR, `ret` takes two words of which each is `i64` or `f64` (`ret i64 %1, f64 %2`), and `callhi` has the type of the second word (`%2 = callhi f64`). The emitter gives each word the first free register of its class. One case needs care: after a call whose first word is a float, the emitter moves `%xmm0` to `%rax` to store it, and a second word that came in `%rax` would be lost; when a `callhi` of an integer follows such a call, `%rax` is moved to `%rdx` first, and `callhi` reads it there.

**Arithmetic at 32 bits.** A binary operation whose type is `Float32` was refused. Upstream works it out at 32 bits (`addss`, `subss`, `mulss`, `divss`) when the expression's type is `Float32`, narrowing a side that is wider or an integer first (`EmitXmm0WidthAdjust`), and at 64 bits otherwise; `mod` widens, calls the runtime and narrows; negation turns the sign bit of the 32-bit value. The same here: `fadd f32` and the others, emitted as the 32-bit instructions. Working these out at 64 bits and narrowing would not print the same: 0.1 + 0.2 in `Float32` is 0.300000011920929 and through 64 bits 0.300000004470348.

`Trunc`, `Round`, `Abs` and `Sqrt` of a `Float32` are widened to 64 bits first. For `Trunc` and `Round` the value is unchanged by widening, so the integer is the one upstream's 32-bit conversion gives; `Abs` is what upstream does; for `Sqrt` upstream has the 32-bit instruction, and the root worked out at 53 bits and rounded to 24 is the same number as the root rounded to 24 directly.

**Operators.** A `class operator` of a record was refused both as a routine and where it is used. The semantic pass already writes the use as a call (`LoweredCall`) and names the routine (`TPointF_Add_D_RTPointFRTPointF`); the lowering now follows the call and lowers the routine like any static method. Nothing else was needed.

**`SetCurrentDir`**, a built-in that was missing: the runtime's routine, with a string made for the call released after it.

- Tests: `recregs` (one record of each class, through plain, static, virtual and chained calls), `single`, `floatfns`, `operators`, `chdir`; two IR unit tests for the two-word forms. 144 programs. `recregs` is left out of the debugger sessions for the reason already listed there (upstream does not clear a small record's `Result`).
- The four projects after this step, in `--mir-own` mode: 1,291 routines refused (from 2,200, counting the build tool's 42 now that it gets that far). Hybrid: the 22 test programs that do not drive the desktop print the same as upstream's builds.
- Two of the projects' test programs (the X11 and Wayland back ends of the UI library) send key presses and pointer moves to the real desktop. They were run once before this was noticed, and typed into the terminal; they are not run any more, and their results in §94 depend on which window had the focus.
- What remains is led by closures: 709 of the refused routines are closures that capture `[Weak] Self`, or routines that contain one.

## 97. Closures with a weak Self; arguments of a call through an interface (18 December 2026)

Third step. Of the 1,291 routines still refused in the four projects, 709 were closures written `procedure [Weak Self] ()`, or the routines that contain one: the lowering built an environment only when it held `Self` strongly.

**A weak `Self`.** Read in upstream's output for a small program:

- the routine that makes the closure does not store `Self` in the environment and take a reference: it calls `_WeakAssign(the field's address, Self)`, which records the place with the runtime;
- the closure reads `Self` from the environment every time it uses it, never from a copy: the runtime clears the place when the object goes, and that may happen while the closure runs;
- a method called on it gets a reference for the call, as any receiver the routine does not hold;
- the environment's cleanup calls `_WeakClear` on the field (already what `mir.synth` writes for a weak field).

The same here. `SelfValue` loads from the environment's field at each use when the closure's `Self` is weak (`FSelfPlace`). A weak capture of anything other than `Self`, a weak field in a block's environment, and a nested routine that takes the address of a weak `Self` are still refused.

**Arguments through an interface.** `LowerIntfCall` took integers, pointers, strings and `var` parameters. Upstream's loop for these calls (`PushIntfCallArgs`) passes each argument at the parameter's declared type as a direct call does: a record by its address, a float in an `xmm` register at the parameter's width, an interface as its two words, an object bound to an interface parameter with its class's table, a closure and a method pointer by the address of their two words. These are lowered now with the routines the direct call already uses (`LowerValueOf`, `IntfArgument`, `ClosureArgument`, `MethodPtrArgument`); a record an argument's call returns is given up when the call returns. A float result is taken from `%xmm0`. Still refused: an open-array argument, a record result, an interface argument that would go on the stack.

- Tests: `weakself` (a closure called after its object is gone, one sharing a parameter and a local beside the weak `Self`, one during which the object goes), `intfcallargs`. 146 programs. `intfcallargs` is left out of the debugger sessions for the reason already listed (an interface `Result` comes through a hidden address).
- The four projects in `--mir-own` mode: 644 routines refused.

## 98. Closures that share closures; fields of what a call returned; interfaces in a chain (18 December 2026)

Fourth step, three groups of the forms the four projects still had refused.

**A closure shared with a closure.** A routine's parameter or local of a `reference to` type that one of its closures uses lives in the environment as two words, and the environment owns the reference to that closure's own environment: its cleanup gives it back (`mir.synth` already wrote that). A parameter's two words are copied in with a reference for the copy, as upstream copies them; a local lives there from the start and is not given up again when the routine ends (the first version released it twice; the heap count showed it).

**A closure or method-pointer field of an object a call returned** (`FSlots[I].Action := nil`, `FHeap[I].Proc()`). Read in upstream's output:

- assignment: where the closure assigned is kept is taken first, then the object (kept until the statement ends), then the two words move: the new environment gets a reference, the old one gives its own back. A method pointer's two words are stored with no counting;
- call: the field's place, the arguments, a reference to the object in the second word for the call, the call; then that reference and the object are given back. A `procedure of object` field is called in the same way;
- compared with nil: the first word.

**Interfaces.**

- The receiver is what a call returns (`W.Backend().StopTimer(Id)`): that call first, into two words of the frame; then the arguments; the object is given back when the call has returned, after the arguments' temporaries. In a chain each link gives its receiver back as soon as its own call returns.
- A method called through an interface that returns an interface: the place for the two words goes ahead of the receiver, cleared before the arguments.
- A weak interface field: its first word is read as any other's to compare it with nil, and a call through it takes no reference. Assigning one stores the table's word and tells the runtime of the object's (`_WeakAssign`); nil the same with no object.
- An interface parameter after another: the registers the earlier ones took are counted, and the routine is refused only when the two words would not both find one.

The refusal of a closure says why now (`closure with shared variable R of type TProcessResult`).

A field declared twice by mistake in section 97 (`FSelfPlace`, already the place of the parent's `Self` in a nested routine) is `FWeakSelf` now.

- Tests: `capclos`, `ownclos`, `intfchain`. 149 programs; `intfchain` is left out of the debugger sessions for the reason already listed (an interface `Result`).
- The four projects in `--mir-own` mode: 412 routines refused.


## 99. Records and interfaces everywhere a closure, a nested routine or a call meets them; weak variables (18 December 2026)

Fifth step. Each form was read in upstream's output first and has a test program; the four projects' refusals were the list to work from.

**Closures.**

- A record with a closure field counts the closure's environment (its second word) among what the record holds, like any counted field.
- A routine and its closures may share an interface (its two words in the environment, which owns the object's reference; a parameter's are copied in with a reference for the copy) and a record with counted fields (it lives in the environment, whose cleanup walks it). A call through a shared interface takes a reference of its own for the statement, as upstream's does.
- A closure written inside a closure shares the outer routine's variables only (upstream refuses anything else) and is made with the environment the outer closure runs with.
- The refusal of a routine whose closures share something not covered says what (`routine whose locals a closure captures: shared variable A of type array[0..1] of Float32`).

**A receiver's reference lasts the statement.** A call through an interface that is not a variable the routine owns took its reference for the call only; upstream keeps it until the statement ends and gives the statement's references back last in, first out. The lowering does the same now. Nothing printed differently before; the order of the releases is upstream's now.

**Interfaces.**

- A method called through an interface that returns a record: the record comes back in the place being assigned, or in a block of the frame. What the place held is given up *and cleared* before the arguments are evaluated; a record that comes through a buffer is cleared again after them; no reference to the receiver is taken. So `R := FTool.Run(R.Output, R.Code)` passes an empty `R.Output`: that is what upstream's build does, and the test (`intfrec`) prints it.
- An interface parameter no longer has to find two registers: its two words are two arguments one after the other, in registers while there are any and then on the stack, as upstream passes them.
- The interface a call returns, used where it stands: as an argument (the call fills two words of the frame, which are lent; the reference is given back when the call it was an argument of has returned), as the value of an interface `Result`, dropped by a statement, and cast to a class (the object, borrowed; the reference lasts until the statement ends).
- An interface place cast to a class is its first word, borrowed.

**Nested routines** may use a record or an interface of the routine they are written in. Upstream hands the nested routine an address for each: of a local record, the record itself; of a record parameter (by value, const or var), the word of the frame that holds the record's address; of an interface, its two words. Both sides follow that, which is also what a hybrid build needs when only one of the two is lowered here.

**Weak variables.** A `[Weak]` object variable of a routine is a word the runtime knows of: `_WeakAssign` writes it (a reference a call handed over is given back after), it is read as it is, a call on it takes a reference for the statement, and `_WeakClear` forgets it when the routine leaves. The IR has a slot kind for it, `managed weak`: the emitter clears the word on entry and lists it in the unwind table with upstream's shape (6), so that an exception passing through the routine has the runtime forget the place too. A weak variable shared with a closure is a word of the environment, which the environment's cleanup clears. Taking its address, `Free` on it and using it from a nested routine are refused.

Differences from upstream:

- a routine whose weak variable lives in the environment has, in upstream's frame, an unused word that it still clears on the way out (`_WeakClear` of a place the runtime was never told of, which does nothing). The lowering has no such word and makes no such call.

- Tests: `recclos`, `caprec`, `nestclos`, `intfrec`, `intfstack`, `intfvals`, `intfcast`, `nestcap`, `weakloc`, `weakcap`; a unit test for the weak slot. 159 programs. `intfcast`, `intfrec`, `intfvals`, `nestcap` and `recclos` are left out of the debugger sessions: upstream shows a `Result` returned through an address as that address, and a record or an interface of the parent in a nested routine as an error or as the frame's bytes.
- The four projects in `--mir-own` mode: 205 routines refused; 9 of the 65 builds complete.

## 100. The order a call's arguments are evaluated in; open arrays of floats and records; a setter upstream did not lower (18 December 2026)

Sixth step, and one correction to code that was already there.

**The order of the arguments: a difference that had gone unseen.** The lowering evaluated a call's arguments in the order they are written. Upstream does not. Before anything else it evaluates, in their order, the arguments it has to keep until the call returns or build aside (`EmitArgHoist`): a list written for an open array, a record or an interface a call returns, an object or a dynamic array a call hands over, and any string that is not a literal, a constant or a plain variable of the routine. Only then the others, in their order. `Two(SayInt('a'), Name('n'), SayInt('b'))` runs `Name` first in upstream's build and ran it second here. No test program and neither of upstream's suites has two such arguments whose order shows, so every check passed; a probe written for the float lists (below) printed its lines in another order and showed it. The lowering follows upstream's order now, in direct calls, calls through a routine's address and calls through an interface (where the parameters are not known and upstream goes by the argument: every string that is not by reference). The test `argorder` prints the order for each kind of argument and of call, and when what the arguments made is given back.

**Open arrays.**

- A list of 32-bit floats written at the call goes in a block of the frame, like the lists of the other simple types.
- A list of records is another thing: the semantic pass types it as a dynamic array, and upstream makes one (`_DynArraySetLength`), copies the records in and passes its elements. So does the lowering, with the same block allocated. Upstream gives the array back after the call only when the list is the call's one argument; with others beside it the array is lost. The lowering always gives it back: `openflt` frees two blocks more than upstream's build, declared in `tests/heap-differences.txt` and listed in UPSTREAM.md.
- An open-array parameter beside float parameters was refused for no reason left standing: its two words are two integer arguments, and the floats have their own registers.

**A property written from a unit that does not see its setter.** The semantic pass turns `Obj.Prop := V` into a call of the setter when it finds the setter's declaration. When the property's class is declared in a unit the writing unit reaches only through another one, it does not find it, and the statement arrives as a plain field write carrying the setter's name. Upstream's backend then makes the call itself: the value first (a string a call made is kept for the call), then the receiver (one a call handed over is kept until the statement ends), then the setter by its symbol, or through the vtable when it is virtual. The lowering does the same for string, object, integer and boolean values. Test: `tests/units/propunit.pas` with two units, run by `tests/own.sh` in both modes (the script now runs every program of `tests/units`, heap counts included).

**Arguments by reference in a call through a routine's address.** The type of such a routine says only that a parameter is by reference, not whether `var` or `out`: the variable's address goes either way, as in a direct call. Test: `closvar`.

**A procedure's local named `Result`** is a local like any other; the lowering took the name for the routine's result and left it without a place. Test: `locresult`.

- Tests: `argorder`, `openflt`, `closvar`, `locresult`, `tests/units/propunit`. 163 programs.
- The four projects in `--mir-own` mode: 131 routines refused; 11 of the 65 builds complete.

## 101. Floats on the stack; records through a routine's address; getters upstream did not lower; lists of closures; for-in over more arrays (18 December 2026)

Seventh step. One more correction to code that was already there, and several things upstream gets wrong that the four projects happen not to trip over.

**When the receiver of a property's getter is released: a second difference that had gone unseen.** In `Make().Name`, where `Name` is read through a getter, upstream releases the object `Make` returned as soon as the getter returns. The lowering kept it until the statement ended, as it does the receiver of a method (which upstream does keep that long). Seen while writing the getter case below; corrected for every getter. Test: `getown`.

**Floats and arguments on the stack.** A call with floats among its arguments was refused when any argument did not fit a register. Each kind counts its own registers (six integer, eight float); what is left over goes on the stack in the order written, lowest address first, in a block kept 16-aligned. A 32-bit float takes the low half of its word. The routine called reads them above its frame. Test: `fltstack`.

**A record returned by a call through a routine's address** (a procedural variable, a method pointer, a closure). Upstream gives each such call a block of the frame of its own, clears it, has the call fill it (through a hidden address that goes ahead of everything, the object or the environment included, or from the two result registers) and copies from there. A record with counted fields is the frame's until the statement ends. Closures, method pointers and interfaces as arguments of such calls go as in a direct call. Test: `indrec`.

**A property read from a unit that does not see its getter.** The companion of section 100's setter: the read arrives as a field access carrying the getter's name, and upstream calls `Class_Getter` by name. So does the lowering. Upstream decides between a direct call and the method table by the slot the semantic pass recorded for the property, not by the getter's declaration; for a getter it did not find, the slot is missing and a virtual getter is **called directly**, whatever the object's class. The lowering follows it: the same code, the same wrong method. Tests: `tests/units/propunit`, `getown`.

**Interfaces compared.** `A = B`, `A <> nil` on interfaces compare the object's word; either side can be a variable, a field, `Result` or what a call returns, which is held until the statement or the condition ends. Test: `intfcmp`.

**Lists of closures** (`TList<TProc>` and the like, nine routines). The generic list reads and writes its elements through typed pointers, so: `P^ := Closure` and `Closure := P^` (the environment of the one coming in gains a reference, the one going out loses one, two words copied), a closure as a `var` or `out` parameter, an open array of closures received, `for C in List` into a closure variable. Two things in upstream's own code for such lists are wrong:

- `P^ = Value` on closures compares the two *places*, not what they hold, so `IndexOf` never finds a closure. The lowering does the same, and the test prints the `-1`.
- A closure a call returns, given straight to another closure as its argument (`P(Get(I))`, which is what `ForEach`, `Any`, `All` and `Where` do), is passed as its first word where the address of the two is expected, and its environment is never released. The closure called reads code bytes as a closure: upstream's build of a program that calls `ForEach` on such a list ends with a segmentation fault. Nothing was changed for it and the test keeps away from those four methods.

Test: `closlist`.

**A call through an address an expression gives:** `TKeyRepeats(FKeyRepeats)(Map, Key)`, a plain pointer cast to a routine type where it is called. The address first, then the arguments, as upstream; as a statement, a counted result nobody takes is released. Test: `indexpr`.

**The string an inherited method returns.** Upstream's ownership rule calls the result of `inherited Name(...)` borrowed: every use takes a reference of its own and the one the call gave is never returned. One block lost each time. The lowering treats it as what it is, the result of a call. Test: `inhstr` (7 blocks more freed, declared in `tests/heap-differences.txt`).

**for-in over more arrays.** An open-array parameter (the bound is the parameter's last index; no array header is read); elements that are records, copied whole into the loop's variable with the references of their counted fields adjusted; a dynamic array a call returns, worked out once, kept in a slot the unwind table lists and released when the loop ends. Test: `forinarr`.

- Tests: `fltstack`, `indrec`, `getown`, `intfcmp`, `closlist`, `indexpr`, `inhstr`, `forinarr`; `tests/units/propunit` extended with getters. 171 programs; 129 `pdr` sessions (two more left out: a record's and an interface's `Result`, kinds already listed).
- The four projects in `--mir-own` mode: 47 routines refused; 18 of the 65 builds complete.

## 102. The four projects build in `--mir-own` mode: interfaces through calls, what closures share, nested routines, constant sets (18 December 2026)

Eighth step, and the second pass over what was still refused. After it no routine of the four projects is refused: the 65 builds complete in `--mir-own` mode, and the test runners that can run unattended print what upstream's builds of them print.

**A fixed array inside a fixed array that is a field** (`FGrid[R][C] := V`). Upstream takes the outer element's address with its index checked, then the value, then the inner index. Test: `arr2d`.

**An element of an array a call returns** (`Names()[I]`). The array is the frame's until the statement ends, in a slot of its own. Test: `callidx`.

**An `out` open array of plain elements** is a `var` one: upstream clears nothing on either side. Test: `outopen`.

**Integers where a float is wanted.** Every integer kind, unsigned included, is converted as a signed 64-bit value (`cvtsi2sdq`), which is what upstream does; `Sqrt` of an integer; a `Float32` given to `Format`, widened. Test: `fltmix`.

**A list written as a dynamic array** (`[A, B, C]` where an `array of T` is wanted). `_DynArraySetLength` from nil, then the elements: a borrowed one gains a reference, one a call returns is moved, a record a call returns is written by the call into its element. The array is the frame's while the elements are worked out. In a call through an interface, an open-array parameter given such a list receives that array, kept until the statement ends. Test: `intfopen`.

**An interface returned by a call through a routine's address.** The caller clears two words of the frame and passes their address ahead of everything, the environment and the object included. Test: `indintf`.

**More receivers and uses of an interface a call returns.** A record-returning method called on it (`Backend().Settings().BlinkMs`): the interface is the frame's until the statement ends, the record goes to a block of the frame. `F() is TClass` and `F() = nil` as arguments. `Supports(Obj, IIntf)` with two arguments, which asks and keeps nothing. Test: `intfrecv`.

**What a closure shares with its routine.** A `procedure of object` (two words that own nothing, copied in when it is a parameter) and a fixed array with nothing counted in it live in the environment like any other shared variable. Test: `envkinds`.

**Nested routines.** One that uses a closure or a `procedure of object` of its parent is handed the address of the parent's two words. One that takes an interface beside the parent's variables: the places first, then the interface's two words, while everything fits the registers. One that makes closures of its own has an environment as any routine does (not yet when those closures use `Self`, which a nested routine has only through its parent; none of the projects does that). Test: `nestkinds`. A for-in over a list, written in a nested routine with the parent's variable as the loop's; a record type declared in the routine that uses it, when the record holds nothing counted. Test: `nestfor`.

**A constant set of more than 64 members** is a bitmap in the data, at the label the semantic pass gave it; `in` asks the runtime as for any large set. Test: `setconst`.

**A `[Weak]` interface field read into a variable.** The two words are read as any field's and the variable takes a reference of its own. Test: `weakintf`.

**A closure field of an object a call returns**, written (`Menu.Item(I).Action := MakeAction(I)`: the object first, then the closure), read into a closure variable and asked about with `Assigned`. `Assigned(F())` of an object a call returns: tested, then released at once. Test: `closfld`.

**One more leak of upstream's that is no longer reproduced.** A closure a call returns, assigned to a closure field, is written over the field's two words and the environment of the closure the field held is never released: one block lost at each assignment after the first (measured: 6 blocks allocated and 3 freed against 5 and 3). The lowering had been reproducing it since closure fields were first lowered, and the list of leaks did not say so. Now the old environment is released once the field has its new closure. Two test programs free more than upstream's builds (`closurefld` 2, `closureret` 1), declared in `tests/heap-differences.txt`.

**A new difference in the debug description.** A nested routine that uses its parent's `Result`: upstream describes it untyped and `pdr` prints an address; blaise-mir describes it with its type. Item 10 of the list in DEBUGGER.md.

- Tests: `arr2d`, `callidx`, `outopen`, `fltmix`, `intfopen`, `indintf`, `intfrecv`, `envkinds`, `nestkinds`, `nestfor`, `setconst`, `weakintf`, `closfld`. 184 programs; 137 `pdr` sessions (five more left out: four for kinds already listed, `nestkinds` for item 10).
- The four projects in `--mir-own` mode: no routine refused; the 65 builds complete. The test runners of three of them (ten programs, 1542 tests) print the same as upstream's builds of them, in hybrid and in `--mir-own` mode. The runners of the fourth open windows and wait for input, and were not run for this section.

## 103. The fourth project's test runners (18 December 2026)

Run with the user at the desk, one at a time, each as built by upstream and as built in `--mir-own` mode. No code changed.

- Twelve runners (717 tests, some ignored on Linux by both builds) print the same and end with 0.
- The X11 runner (18 tests) opens windows and sends pointer and key events through XTEST. One test fails in both builds: it reads back the pointer position after a faked move, and the position it reports depends on the session (upstream's build gave two different positions in three runs). In two of the three runs the builds print the same; in the first the reported position differed.
- The Wayland runner (7 tests) fails one test in both builds, with the same message (the keymap the compositor sent).
- None of them waits for the user: the windows are opened and closed by the tests, with bounded waits.

## 104. The optimiser, stage 0: a switch and a measure (18 December 2026)

The code blaise-mir writes is larger than upstream's (section 102's builds: between 4% and 11% more code): every value has a place in the frame, an address is computed as a value before it is used, and a comparison is made into 0 or 1 before the jump tests it. The plan, in stages: addresses folded into the instructions that use them; cleanup of the IR inside a block; register allocation over live intervals; jumps and conditions; retain/release pairs that cancel; then the numbers, and the decision whether the optimiser is on by default. Not in the plan: inlining, loops, vectors, other targets.

The rules for every stage:

- `--mir-opt` turns the optimiser on. Without it the assembly written does not change by a byte: checked at each stage on the 184 test programs in both modes and on the compiler, against the binary of the stage before.
- With it: the same output and the same heap counts as upstream's builds, and the whole chain run a second time with the optimiser on.
- With `--debug-opdf` the optimiser is off, so the debug descriptions and the `pdr` sessions stay as they are.
- The runtime's objects built with the optimiser are cached apart (`rtl/mir-opt`).

`tools/measure.sh` gives the numbers a stage is judged by: the Blaise compiler and blaise-mir, each built by upstream, by `--mir-own` and by `--mir-own --mir-opt`; code size, instructions, and the time each build of the compiler takes to compile the compiler. The start, with a switch that does nothing yet:

| | upstream | `--mir-own` |
|---|---|---|
| Blaise compiler, code | 5,806,431 bytes | 6,928,829 bytes (+19%) |
| Blaise compiler, instructions | 1,324,240 | 1,590,050 (+20%) |
| blaise-mir, code | 7,173,899 bytes | 8,640,205 bytes (+20%) |
| blaise-mir, instructions | 1,656,014 | 1,990,459 (+20%) |
| compiling the compiler (user + system, best of 3) | 25.3 s | 18.8 s |

The three compilers write the same compiler. The `--mir-own` build is larger and yet faster: what it spends on moves to and from the frame it saves elsewhere (values kept in registers across a loop, no push and pop around every operand).

- Files: `mir.opt.pas` (the switch), `BlaiseMir.pas` (the option; off with `--debug-opdf`; the cache apart), `tools/measure.sh`.
- Checked: without the switch, the assembly of 368 builds (184 programs, two modes) and of the compiler is the one the previous commit writes.

## 105. The optimiser, stage 1: addresses inside the instructions (18 December 2026)

The lowering computes every address as a value: `slotaddr`, `symaddr`, an object plus the offset of a field; a load or a store then goes through the register that holds it. The machine does all of it in one instruction.

- **In the IR** a load or a store can now name what its address starts from and a constant to add: `load i64, %3, 8`, `load i64, $tmp, 8`, `store i64 %1, @Count` (`Addr`, `Disp` in `mir.instr`; printed, parsed and verified). The lowering still writes only the plain form.
- **`MirFoldAddresses`** (`mir.opt`) rewrites the loads and stores. A register assigned once that holds the address of a slot or of a symbol, with or without a constant added, is the same in every block, and is replaced everywhere. A register plus a constant is replaced by the register and the constant only inside a block and while neither is assigned again: registers are not in SSA form. **`MirDropDeadValues`** then removes the address computations nothing reads.
- **The emitter** writes the memory operand whole (`-56(%rbp)`, `8(%rbx)`, `Sym+8(%rip)`), uses the machine register an address lives in as the base, and writes a constant to memory without loading it.
- Every new form of instruction was assembled by blaise-mir's assembler, by upstream's (the two objects are the same) and by GNU `as` (the same bytes).

Measured (`tools/measure.sh`; the four projects: the code of their 65 builds added up):

| | upstream | `--mir-own` | with `--mir-opt` |
|---|---|---|---|
| Blaise compiler, code | 5,806,431 | 6,928,829 | 5,827,443 |
| the four projects, code | 104,839,743 | 105,270,601 | 91,952,084 |

Two things the chain found, which the checks on the test programs had not:

- blaise-mir could not compile the new unit: an array index that is a call's field (`Defs[Blk.Instr(J).Dest]`) inside `Inc` is a form the lowering refuses. The unit is written without it. `selfhost.sh` is the check that says so.
- `link.sh` and `selfhost.sh` looked for the runtime's objects in `rtl/mir`; an optimised build keeps them in `rtl/mir-opt`. They follow `BLAISE_MIR_OPT` now.

## 106. The optimiser, stage 2: cleanup inside a block (18 December 2026)

**`MirCleanBlocks`** goes down each block knowing what it can of the registers and of memory.

- **Constants and copies.** A register that holds a constant is read as the constant; a register that is a copy of another is read as the other; a conversion or an operation on constants is the constant. A narrow value is kept zero-extended in its register, so the constant written is the bits the register would hold (`trunc i64 -1 to i32` is 4294967295). A register assigned once in the function holds the same value wherever it is read, and its constant or source is known in every block; anything else is known from the assignment to the next assignment, inside the block.
- **Values made before.** An operation, a comparison or a conversion on the same operands, and a load from the same place, is not made again while the operands and the place are unchanged. A load after a store to the same place is the value stored.
- **What a store or a call may change.** A store forgets what was read from any place it may overlap: the same base and bytes that meet; any place reached through a register, unless the other is a slot whose address nothing takes. A call, a retain or a release (it may run a destructor) forgets all of memory but those slots.
- **Nothing with an effect is removed**: no store, call, retain, release, and no load. Only values recomputed. `MirDropDeadValues` now removes any computation without effect whose result nothing reads.
- `slotaddr` and `symaddr` take the constant too (`symaddr @__ms2, 24`, the characters of a string literal: one `leaq`).

| | upstream | `--mir-own` | stage 1 | stage 2 |
|---|---|---|---|---|
| Blaise compiler, code | 5,806,431 | 6,928,829 | 5,827,443 | 5,466,055 |
| Blaise compiler, instructions | 1,324,240 | 1,590,050 | | 1,113,802 |
| blaise-mir, code | 7,217,433 | 8,697,117 | | 6,872,711 |
| the four projects, code | 104,839,743 | 105,270,601 | 91,952,084 | 88,873,747 |
| compiling the compiler (best of 3) | 22.0 s | 17.2 s | | 16.8 s |

Checked for the two stages together (one run of the chain for both):

- Without `--mir-opt`: the assembly of 368 builds (184 programs, two modes) and of the compiler is byte for byte what the commit before the optimiser writes.
- With it: the 184 programs in both modes, same output and same heap counts as upstream's builds (the declared differences apart); the optimised compiler compiles the compiler to the same file.
- The chain twice, plain and with `BLAISE_MIR_OPT=1`: 46 lines `ok` in each, the same lines (the sizes apart), no `FAIL`. The two were run side by side in two copies of the repository; the steps that open network ports take a lock, after a first attempt in which the HTTP test of one run found the port taken by the other.
- The four projects built with `--mir-own --mir-opt`: 65 of 65; the ten test runners that need no display (1542 tests) print what upstream's builds print.
- Unit tests: 99 (six new: the forms of address, the folding, the cleanup).

## 107. The optimiser, stage 3: where the registers live (18 December 2026)

Two parts, both only with `--mir-opt`.

**The emitter works in the homes.** A register of the IR that lives in a machine register is compared, used as the base of an address and stored from there, instead of being copied to `%rax` first; a store whose address is in `%rax` takes its value through `%rcx`. After a routine is written, a pass over its text (`Peephole`) joins `mov X, %rax` / `movq %rax, D` into one instruction when nothing reads `%rax` afterwards: it looks at most 64 lines ahead, an emitter's label, a direct call or a jump end the look with "dead", a load into `%rax` too, anything it does not know with "live". Instructions on `%xmm` registers are left alone.

**`TMirHomes.Allocate`: a linear scan** over the intervals in which each register of the IR is alive, in place of the count of uses.

- Liveness is computed on sets of any size: the limit of 64 registers is gone. A `try` has two successors, its body and its handler, so a routine with a `try` is allocated like any other; a register alive on entry to a handler is kept in a frame cell of its own, because the handler is entered from anywhere in the body.
- A register not alive across a call may take `%r10` or `%r11`, which no call preserves and no prologue saves. One alive across a call takes `%rbx`, `%r12`-`%r15`; a callee-saved register is opened (and saved in the prologue) only for an interval heavy enough, the weight being the uses with 8 to the depth of the loop.
- Two registers whose intervals do not meet share a machine register, and those left in the frame share a cell.
- A routine built for a debugger (`--debug`) keeps the old homes: its variables have to stay where the tables say.

| | upstream | `--mir-own` | stage 2 | stage 3 |
|---|---|---|---|---|
| Blaise compiler, code | 5,806,431 | 6,928,829 | 5,466,055 | 4,931,686 |
| the four projects, code | 104,839,743 | 105,270,601 | 88,873,747 | 81,860,113 |

Stages 3 and 4 went through the chain together: the checks and the times are in the next section. Unit tests for this stage: three (places shared by registers that do not meet; a register a handler reads stays in the frame; more than sixty-four registers in one routine).

Not done, because the assemblers (this one and upstream's) lack the forms: `testb`, and `imulq` with three operands on a source other than `%rax`.

## 108. The optimiser, stage 4: jumps and conditions (18 December 2026)

**`MirSimplifyJumps`**, on the IR, up to eight rounds:

- a block that only jumps is jumped over; a block that only branches is copied into the jump that reaches it;
- a conditional branch on a register that a block before it has just set, and that the block reached tests again, goes straight where the second test would send it: `A and B`, `A or B` branch on each part, and the register that carried the result is no longer written;
- `not` of a comparison is the opposite comparison; `not` of any other boolean is "is not 1";
- a branch on a constant, or with both ways equal, is a jump; a block nothing reaches is removed; a block with one predecessor that ends in a jump to it is joined to it.

The first and the last block of a routine are never touched (entry, and the exit the unwinder's tables point at).

**A narrow value against a constant** is compared with the constant in the instruction (`cmpl $c, %eax`).

**The test for nil before a retain or a release** — decided by measure, as the plan asked. The plain build tests the pointer and skips the call when it is nil (`testq`, `je`: 9 bytes at each of 70,878 places in the compiler); the runtime's routines make the same test themselves. On the compiler compiling itself (best of 3, idle machine):

| | code | time |
|---|---|---|
| test kept | 4,865,856 | 15.93 s |
| test before a release only | 4,612,239 | 15.77 s |
| no test | 4,225,134 | 15.99 s |

The times are within the noise of one another (the same binary varies by 0.1-0.3 s between runs); the size is not. With `--mir-opt` the test is not written. Without it nothing changes.

| | upstream | `--mir-own` | stage 2 | stages 3 and 4 |
|---|---|---|---|---|
| Blaise compiler, code | 5,806,431 | 6,928,829 | 5,466,055 | 4,191,140 |
| Blaise compiler, instructions | 1,324,240 | 1,590,050 | 1,113,802 | 839,328 |
| blaise-mir, code | 7,275,101 | 8,772,685 | | 5,298,900 |
| the four projects, code | 104,839,743 | 105,270,601 | 88,873,747 | 72,331,160 |
| compiling the compiler (best of 3) | 23.4 s | 17.4 s | 16.8 s | 16.0 s |

(blaise-mir's own figures grew with its source: the optimiser is part of it.) The optimised compiler is 28% smaller than upstream's build of the same source and compiles the compiler in 69% of its time.

Checked for stages 3 and 4 together:

- Without `--mir-opt`: the assembly of 368 builds and of the compiler is byte for byte what the commit before the optimiser writes.
- With it: the 184 programs in both modes, same output and heap counts as before; the optimised compiler compiles the compiler to the same file as upstream's and the plain one.
- The chain twice, plain and with `BLAISE_MIR_OPT=1`: 46 lines `ok` in each, the same lines (numbers apart), no `FAIL`.
- The four projects with `--mir-own --mir-opt`: 65 of 65 built; the ten test runners that need no display print what upstream's builds print.
- Unit tests: 104 (two new for this stage: a condition with `and` branches on each part; a branch on a negation).

## 109. The optimiser, stage 5: retain and release in pairs (18 December 2026)

The plan: remove a retain and the release that undoes it when they are in the same block and nothing between them can free the object, in the cases that can be proved. Measured first, on the IR of the optimised compiler (28,011 retains, 42,826 releases):

- 16,156 pairs on the same register inside one block. In every one there is a call between the two; with nothing but loads, stores and arithmetic between: none. Those were the holds of a receiver or of an argument for the length of a call, which is what they are for.
- A release followed at once by a retain of the same register: 4.
- A hold on an object that a variable of the routine also keeps, the variable's address never taken: 35. The lowering already takes no hold when the receiver is read from a local variable; these are parameters read through a cast.

The 35 look removable and are not. `Free` is a release: a method called on the object, or anything it calls, may release it once more than it retained (`Self.Free()` inside a method, observed on upstream's build: the destructor runs when the count the caller's hold kept reaches zero, not at the `Free`). With the hold, the destructor runs after the call returns; without it, inside the call. No call can be shown not to do that, so the order in which the destructors print could change. **Nothing is removed**: the stage ends with no pass, by its own rule.

What stays from it is `tests/programs/arcpairs.pas`: holds on objects that a local, a record's field, a cast parameter and a global keep, across calls that return, raise inside a `try` and raise out of the routine, its destructors printing. It joins the programs every check runs (185 now), plain and optimised.

## 110. The optimiser: where it stands (18 December 2026)

| | upstream | `--mir-own` | `--mir-own --mir-opt` |
|---|---|---|---|
| Blaise compiler, code | 5,806,431 | 6,928,829 | 4,191,140 |
| Blaise compiler, instructions | 1,324,240 | 1,590,050 | 839,328 |
| blaise-mir, code | 7,275,101 | 8,772,685 | 5,298,900 |
| four other Blaise projects (65 programs), code | 104,839,743 | 105,270,601 | 72,331,160 |
| compiling the compiler (best of 3) | 23.4 s | 17.4 s | 16.0 s |

The aim was code no larger than upstream's and times no worse: the optimised code is 28% smaller on the compiler and 31% smaller on the four projects, and the optimised compiler does its work in 69% of the time of upstream's build of it.

The last run of the chain, on the stages together and with the new program: plain and with `BLAISE_MIR_OPT=1`, 46 lines `ok` in each, the same lines, no `FAIL`; 185 programs.

What the optimiser does not do, by plan: inlining, anything on loops, vectors, other targets. What it could not do: retain/release pairs (section 109).

`--mir-opt` is still off by default. Without it the code is, byte for byte, what it was before the optimiser; a build for `--debug-opdf` is never optimised. Whether it becomes the default is an open decision.

## 111. The pin moves to upstream `22dca1fc` (18 December 2026)

Thirty-seven upstream commits past `1d36ee84`, among them the fixes for the leaks and the compile stop its author was told of from another project (the strings `DoubleToStr` and the platform built-ins return, `case F() of` on a string, `ListDirectory`, the memory of ended fibers, `@S[I]` on a `const` string parameter, `@Result` in a small routine). Those reproductions were run again on upstream's build and on blaise-mir's, plain and optimised: flat memory, no crash, in all three.

What the move asked of this project:

- **Nothing to build it**: `./build.sh`, the unit tests and `check.sh` passed as they were.
- **`casestr` leaves `tests/heap-differences.txt`**: upstream now releases the selector of a `case` over a string a call made (`53e66712`), as blaise-mir already did; the two builds count the same. Fifteen programs remain in the list, each with the number it had.
- **`@S[I]` on a `const` string parameter** was refused by the lowering, because upstream's code for it released a reference the parameter never held. Upstream now takes the address in the string as it is (`68762431`, `TAddrOfExpr.BorrowedStr`), and so does the lowering: no `_StringUnique`, the same range check. New program `constbyte.pas` (186 programs).
- The runtime's fixes (`_StringDisown`, the float conversions allocating at count 0) come with the runtime's sources, which are compiled as they are.

Checked: the chain plain and with `BLAISE_MIR_OPT=1`, 46 lines `ok` each, no `FAIL`; the four projects rebuilt with upstream's new compiler (65 of 65) and with blaise-mir plain and optimised (65 of 65 each), their ten test runners printing the same in the three builds. Code of the 65 programs: upstream 104,873,242 bytes, `--mir-own` 105,299,359, optimised 72,356,322.

One thing learnt on the way: the upstream compiler the checks compare against has to be built the way `pasbuild` builds it. Built with `--rtl-src` it is a different file, and "the compiler rebuilds upstream's compiler identically" fails although nothing is wrong.

## 112. Upstream's new test programs, and two forms they brought (18 December 2026)

The commits between the two pins add or change 24 test files. The 66 whole programs in the added lines were taken out and each built four ways: upstream, hybrid, `--mir-own`, `--mir-own --mir-opt`; output, exit code and heap counts compared.

- 20 are not programs upstream compiles on their own (they are there to be refused, or need a second unit).
- 17 are the same in the four builds.
- 26 stop in `--mir-own` with a routine refused; hybrid builds them, with upstream's body for that routine. None of them is a routine that was lowered before the move: of these programs, the ones the old upstream compiled were refused by the old pair too, for the same reasons; the others use what upstream has just added. The reasons, by family: a closure that shares a record or an array of its routine; a routine that declares types of its own; a static array passed or returned by value; the address of a byte of a string that is a record's field (`@R.S[I]`); a class-level array constant; an array constant or an element write in the program's own block; `SingleToStr`. They are listed in STATUS.md.
- 1 stops in `--mir-own` at the data: a table of constants of an enumeration its routine declares.
- 1 differs only in the program's own name inside an error message that upstream's build prints too.
- 1 linked into a program that could not start, and showed a gap older than the move (below).

Two forms were added.

**An array constant given to a dynamic array** (upstream `e1413426`). The semantic pass wraps the constant in a call no source can write, `__ArrayConstCopy(C)`; upstream's backend turns it into `_DynArrayFromElems(data, count, element size, hook)`, whose result is owned as a function's is. The lowering does the same, with the hook `DynElemHook` gives for the element type. Program `arrconst.pas`: assignments, value and const arguments, results, a record's field, strings and integers, a loop; the constant is unchanged after each.

**Generic routines that are no methods** (`function Pick<T>(const V: T): T`). Their instances are in `GenericFuncInstances` of the program and of each unit, which the driver never walked: in hybrid mode the instance kept upstream's body unnoticed (`unmet` in the report); in `--mir-own` mode the call was left pointing at a symbol nobody defined, and the linker, taking it for a C routine, wrote a program the loader refused. Nothing in the compiler, the standard library or the projects uses one, which is how it went unseen. `MirFuncInstances` now lowers each instance once in the module, after the unit's other routines as upstream writes them, with the declaring unit as its scope. Program `genfuncs.pas`: records, strings, integers and objects through four generic routines.

In a debugger `genfuncs` shows a known difference, declared in `tests/debug.sh` with the others of its kind: upstream does not clear a small record's `Result` before its first assignment, so `pdr` prints what the frame held.

Checked: the chain plain and with `BLAISE_MIR_OPT=1`; all steps passed but the debugger's on `genfuncs`, for the reason above; that step, run again in both modes with the difference declared, passes (188 programs, 140 sessions compared). The compiler: 4408 routines through the IR, none kept. The four projects were rebuilt with these sources in both modes (65 of 65) and their tests print what upstream's builds print.

The figures at the new pin (`tools/measure.sh 3`, idle machine):

| | upstream | `--mir-own` | `--mir-own --mir-opt` |
|---|---|---|---|
| Blaise compiler, code | 5,828,570 | 6,954,283 | 4,206,889 |
| Blaise compiler, instructions | 1,329,542 | 1,596,331 | 843,070 |
| blaise-mir, code | 7,302,433 | 8,805,307 | 5,318,713 |
| four other Blaise projects (65 programs), code | 104,873,242 | 105,299,359 | 72,356,322 |
| compiling the compiler (best of 3) | 23.6 s | 17.9 s | 16.6 s |

The three compilers write the same compiler. The compile test outside the repository was run again too: its seven programs build with upstream and with `--mir-own`, and its own checks pass on both builds.

## 113. The pin moves to upstream `e23fa5c0` (18 December 2026)

Eleven upstream commits past `22dca1fc`: generic routines declared forward and exported from a unit, a routine declared and never given a body reported, types of one name in two units (their methods, static members, operators, debug records), the unit of a qualified receiver kept (`Unit.V.F := 1`), a type's array constants exported under the unit's name, a set of a unit-qualified enumeration.

What the move asked of this project:

- **A reference compiler built in two steps.** The compiler the checks compare against was built from the one of the pin before, as always; but a compiler built that way is not the file the new sources give when they build themselves, and "the compiler rebuilds upstream's compiler identically" needs that file. So: the old reference builds the new sources, the result builds them again (7,646,024 bytes, and a third build gives the same bytes). UPSTREAM.md now says so under "Moving the pin". The release binary (v0.16.2) no longer compiles upstream's sources at all; a compiler of `22dca1fc` does.
- **Nothing to build it**: `./build.sh` and the whole chain passed with the sources as they were.

Checked: the chain plain and with `BLAISE_MIR_OPT=1`, 46 lines `ok` each, no `FAIL`. The compiler: 4448 routines through the IR, none kept; the compiler's tests: 6470, the one failure upstream's build has too. `tests/upstream-bugs/case-selector-temporary.pas` was run again: upstream's build still takes the wrong branch.

**Upstream's new test programs.** The whole programs in the test lines the eleven commits add were taken out and built four ways (upstream, hybrid, `--mir-own`, `--mir-own --mir-opt`), comparing output, exit code and heap counts.

- Programs of one file, 18: 4 are the same in the four builds; 14 are not programs upstream compiles on their own (7 are there to be refused, 7 need the units of another test).
- Programs of several units, 13: 9 are the same in the four builds; 2 are there to be refused; 2 stop in `--mir-own` with a routine refused, and hybrid builds them, printing what upstream's build prints. One uses a class-level array constant, a form already in the list of STATUS.md. The other is the test of the qualified receiver, and shows the one thing the move took away:

**`Unit.Arr[I] := V` is refused in `--mir-own` at this pin.** Until `90077381` the parser dropped the unit's name and the statement arrived as an element write to a module-level array, which the lowering takes. Now the target arrives as a chain whose base names the unit, and the lowering answers "element write to an array that is not a field". Nothing in the compiler, the standard library, the test suites or the test programs writes that. Eleven other forms through a unit's name were built with the old pair and the new one: none changed. Four of them were refused before and still are: an assignment to another unit's variable (`Unit.X := 1`, the same for a string and a dynamic array) and `Unit.O.Free()`; reads, fields, methods, static members and `Inc` are taken. The next section gives the element write back.

Not done at this pin yet: the four projects, the compile test outside the repository and the figures of `tools/measure.sh`; they follow the change of the next section.

## 114. The order of an element write, and `Unit.Arr[I] := V` (18 December 2026)

Giving back the form the pin took away (section 113) meant reading how upstream's backend writes an element. It showed that blaise-mir had been writing some element writes in another order than upstream **since its first pin**: the rule is upstream's `8eea6e38` of 27 November 2026, older than every commit this project has been pinned to. No check had seen it, because no program here, nor the compiler, the standard library or the projects, has a value that changes what its own index reads.

**What differed.** In `A[I] := V`, when `V` may run code (upstream's `ExprMayCall`):

- *A fixed array* (a local, a module-level variable, a field, a `var` parameter). Upstream takes the index first, with its range check, and keeps it, unless the index is a literal; then the value. blaise-mir took the value first. So in `A[N] := Bump()`, where `Bump` changes `N`, the two builds wrote two different elements; and the texts an index and a value print came out in the other order.
- *A fixed array that is an element of a fixed array in a field* (`F.M[I][J] := V`). Upstream: the inner index, the value, and only then the outer index, read and checked. blaise-mir found the inner array first.
- *An owned value and a check that comes after it.* For a dynamic array the index is checked before the value and again after, since the value may have shortened the array. If the second check raises, upstream gives back the reference the value came with; blaise-mir lost it. The same where the outer index of the form above is out of range. This was a block blaise-mir leaked and upstream did not.
- *A dynamic array that is an element of another array* (`AA[I][J] := V`). Upstream reads the inner array once and, where the index or the value may run code, keeps a reference on it to the statement's end, so that a value which empties or replaces it cannot make the store land in freed memory. blaise-mir read it once and kept no reference.

Where the value runs no code the two orders cannot be told apart, and nothing changed.

The new program `tests/programs/elemorder.pas` (99 lines printed) has each of these: fixed and dynamic arrays as a local, at module level, as a field of `Self`, of an object and of a record, as a `var` parameter; fixed arrays nested in a field; a fixed array of dynamic arrays; a value that changes its index, one that empties the array, one that frees it; the out-of-range cases. Built by the compiler of before this section it printed 23 lines differently from upstream's build and left 7 blocks allocated where upstream's leaves 2. Now the four builds print the same and count the same (159 allocated, 157 freed).

**`Unit.Arr[I] := V`.** The target arrives with the identifier as its base, carrying the unit and the name the array has in the program. A fixed array is written at its fixed address, as one written bare is; a dynamic one is read once before the index and the value and kept alive as above. `tests/units/qualarr` (two units that export arrays of one name, written and read through each unit's name, with values that run code) is in `tests/own.sh` with the other programs of several units. Upstream's own test of the qualified receiver still stops in `--mir-own`, at `Unit.O.Free()`, one of the forms that were refused before the move too.

**What was compared, and what was not.** Only the element write was read against upstream's backend for the order of its parts. Other statements whose parts may run code (a field or a property written with a value that calls, compound assignments) were not gone through for this; the checks that exist cover them only as far as a program happens to depend on the order. Writing the program also met four forms the lowering refuses, as it did before: `SetLength` of a dynamic array of dynamic arrays; a record that has a fixed array of strings as a field; a local fixed array of fixed arrays of strings; an element of a dynamic array that is itself an element of a fixed array in a field of `Self`, when the outer index is a call. They are in STATUS.md.

Checked: the chain plain and with `BLAISE_MIR_OPT=1`, 46 lines `ok` each, no `FAIL` (189 programs, 141 debugger sessions compared, 4448 routines of the compiler through the IR, none kept). The four projects rebuilt with upstream's compiler of the new pin and with blaise-mir plain and optimised: 65 of 65 each, none with a routine refused, the ten test runners that need no display printing what upstream's builds print. The compile test outside the repository, moved to its current commit (which asks for upstream `e23fa5c0`): its seven programs build with upstream and with `--mir-own`, and its own checks pass on both builds.

The figures at this pin (`tools/measure.sh 3`, idle machine):

| | upstream | `--mir-own` | `--mir-own --mir-opt` |
|---|---|---|---|
| Blaise compiler, code | 5,838,291 | 6,961,771 | 4,213,481 |
| Blaise compiler, instructions | 1,332,411 | 1,598,696 | 844,952 |
| blaise-mir, code | 7,317,500 | 8,819,723 | 5,329,977 |
| four other Blaise projects (65 programs), code | 104,873,999 | 105,318,834 | 72,364,048 |
| compiling the compiler (best of 3) | 22.3 s | 17.4 s | 16.1 s |

The three compilers write the same compiler.

## 115. The pin moves to upstream `ea91d220` (19 December 2026)

Eleven upstream commits past `e23fa5c0`: a constant's visibility checked when it is read through an instance, a static variable's visibility kept in the unit cache, an inherited constant or static variable found by the descendant's name, the values of an enumeration subrange, set ranges over explicit ordinals, a member name shared by two enumerations chosen by the set it goes into, the overload for the argument's own enumeration, the generic methods of same-named types kept apart, an implementation required to repeat its declaration's parameter names (`f098bdef`: a new compile error), a Mach-O fix, and a pointer-sized slot for a `var` parameter on x86-64.

What the move asked of this project: nothing. The reference compiler was built in two steps as UPSTREAM.md says (7,651,240 bytes; a third build gives the same file); `./build.sh` and the whole chain passed with the sources as they were, the new rule on parameter names included.

Checked: the chain plain and with `BLAISE_MIR_OPT=1`, 46 lines `ok` each, no `FAIL`. 189 programs, 141 debugger sessions; the compiler: 4456 routines through the IR, none kept; the compiler's tests: 6482, the one failure upstream's build has too.

**Upstream's new test programs**, built four ways as in section 113.

- Programs of one file, 9: 3 are the same in the four builds; 3 need the units of another test; 3 stop in `--mir-own`, and hybrid builds them, printing what upstream's build prints. The three have a `for … in` whose loop variable is a module-level variable, which the lowering has always refused; one of them the compiler of the pin before built too, and it was refused then as now.
- Programs of several units, 6: 3 are the same in the four builds; 3 stop in `--mir-own` (hybrid: the same output). One for the `for … in` above; one for a class-level array constant; one is the test of inherited members, whose main body reads a member through a module-level variable. That program's statements, put one to a routine, show what is taken and what is not: constants, static variables, static properties and procedural static variables read and written through a descendant's name or an instance are lowered and print the same; `Inc` of a static variable, an element written in a static array variable and the class-level array constant are refused, as they were at the pin before when written with the declaring class's name. Nothing the lowering took before is refused now.

**The four projects, and a correction to sections 111 and 114.** The copies of the four projects were lost with the machine's temporary files and were made again from the projects' current sources, built from nothing by `pasbuild`. That showed something the earlier runs could not: BlaiseUI and hexagram at the commits used so far (8 December) no longer compile from nothing with upstream's compiler, and did not at `22dca1fc` or `e23fa5c0` either (an enumeration member used in a unit that does not name the declaring unit: `Undeclared identifier 'smBilinear'`). The "65 of 65 with upstream's new compiler" of sections 111 and 114 were true of the commands replayed, but those commands found the unit files compiled at the first pin beside the sources; they were not builds from nothing. This time they are: BlaiseUI at `67bfdf2` and hexagram at `5a165fa` (both of 17 December), basedb and PasBuild as before, every module installed and its tests compiled by `pasbuild` with upstream's compiler of this pin, then the same 65 compiler runs repeated with blaise-mir plain and optimised: 65 of 65 each, no routine refused, the ten test runners that need no display (1545 tests) printing what upstream's builds print. BlaiseUI's own tests are in the paragraph that closes this section.

The compile test outside the repository stays at its commit (it does not follow the pin): its seven programs build with upstream and with `--mir-own`, and its own checks pass on both builds.

The figures at this pin (`tools/measure.sh 3`, idle machine):

| | upstream | `--mir-own` | `--mir-own --mir-opt` |
|---|---|---|---|
| Blaise compiler, code | 5,841,968 | 6,968,187 | 4,217,529 |
| Blaise compiler, instructions | 1,333,630 | 1,600,288 | 845,795 |
| blaise-mir, code | 7,321,349 | 8,826,555 | 5,334,345 |
| four other Blaise projects (65 programs), code | 104,919,070 | 105,406,234 | 72,418,280 |
| compiling the compiler (best of 3) | 22.1 s | 17.3 s | 16.0 s |

The three compilers write the same compiler.

**BlaiseUI's tests, run afterwards with the user at the screen.** The fourteen test runners of BlaiseUI at `67bfdf2`, each built by upstream, by blaise-mir and by blaise-mir optimised: the three builds print the same in all fourteen. Twelve pass (717 tests). Two fail in the same way in the three builds, upstream's included, and with BlaiseUI of 8 December built by the compiler of `22dca1fc` as well, so neither compiler nor this project is the cause:

- `platform-x11`, `TestPointerInputThroughXTest`: the test sends a pointer motion to a point of the screen and expects the window to report the same point, which holds only if the window manager opens the window at the screen's origin. Read from the test's source; the position reported changed between runs of the same binary ((47, 37), then (0, 0)).
- `platform-wayland`, `TestKeymapLoadedThroughXkb`: the test asks for the keymap straight after the platform is created, and the compositor's keymap has not arrived yet: the keyboard is requested during the constructor's second roundtrip, and the answer comes after it. Shown with a debugger: in that test the keymap is never loaded before the question, and with one more roundtrip made first the runner prints `OK (7 tests)`, three times of three.

Both passed on 17 December in another desktop session; why they did then was not looked into.

**A test for the one commit that touches code generation.** `ea91d220` gives a `var` or `out` parameter a pointer-sized slot; before it, a parameter by reference of a record type without fields got no room and its address went over the saved frame pointer. The emitter of this project sizes such a slot by the address, so nothing changed here, but no test said so. `tests/programs/emptyrecref.pas`, reduced from upstream's test of the fix: built by upstream `e23fa5c0` it prints its lines and ends with a segmentation fault; built by upstream `ea91d220`, by `--mir-own` and by `--mir-own --mir-opt` it prints the same and ends with 0. Upstream's test whole builds in hybrid mode and prints what is expected; `--mir-own` refuses its main body, for which form was not looked into. The program's debugger session is left out of the comparison (now 49, 141 compared): upstream describes the `Result` of a record type without fields with no type, as it does an interface's. Run for this addition, plain and optimised: `check.sh --self`, `own.sh`, `debug.sh`, `leak.sh`, `data.sh`; not the whole chain.

**How fast the code runs.** Asked by the user; until now the only time measured was the compiler compiling itself (the table above: 22.1 s built by upstream, 17.3 s by `--mir-own`, 16.0 s with `--mir-opt`: 22% and 27% less). The four projects had been compared for output and size, never for time. The test runners of the four projects that need no display, each in its three builds, best of 7 runs, user plus system seconds:

| test runner | upstream | `--mir-own` | `--mir-own --mir-opt` |
|---|---|---|---|
| hexagram `ui` (307 tests) | 56.80 | 50.13 (-12%) | 43.35 (-24%) |
| hexagram `spikes` (5 tests) | 5.01 | 5.07 (+1%) | 5.16 (+3%) |
| hexagram `lang` (153 tests) | 0.80 | 0.68 (-15%) | 0.63 (-21%) |
| PasBuild (637 tests) | 0.34 | 0.34 | 0.34 |
| basedb (26 tests) | 0.20 | 0.20 | 0.20 |

The other five runners of hexagram end in under 0.05 s, with a clock that counts hundredths: they say nothing. Where a runner computes, the gain is near the compiler's; PasBuild's and basedb's do not move. `spikes` is slightly slower in blaise-mir's builds, and whether that is noise or a real difference was not looked into. What these figures are not: the machine was not fully idle while they were taken (one other job was waiting on the network), they are test runners and not workloads, and the web server of the compile test was not timed at all, which would take the same load on both builds.

## 116. Upstream's rules for work done with an assistant (19 December 2026)

Upstream's `CONTRIBUTING.adoc` now has a section on AI-assisted contributions, and `docs/coding-assistants.adoc` behind it. Read in full and held against this repository:

- **Attribution.** A commit ends with `Assisted-by: AGENT_NAME:MODEL_VERSION`; a `Co-Authored-By` line naming an assistant is not accepted. The 139 commits before this one carried `Co-Authored-By: Claude Fable 5.2`. From this one on they carry `Assisted-by: Claude:claude-fable-5-2`, and `CLAUDE.md` says so. The earlier ones were reworded the same day, on the owner's decision: that one line of each message and nothing else, so every tree, date and author is what it was and every commit hash is new. The three hashes this log cites (sections on the first state, on the 59 routines and on `builtins2`) are the new ones.
- **Sign-off.** No commit has a `Signed-off-by` line, of a person or of an assistant. Only the owner can add one.
- **Sessions and identities.** No commit and no file links a session or a transcript; author and committer of every commit are the owner.
- **The dialect.** Searched in `src/`: no inline `var`, no column-aligned assignment or declaration, 234 text block delimiters. Two expected strings in the unit tests are still two lines joined with `+ LineEnding +` and `+ #10 +` (`mir.splice.tests.pas`, `mir.ir.tests.pas`); left, since each is compared character by character and has no line end after its last line.
- **Not met.** The source files begin with a header of their own, not with upstream's licence header. The commit messages were not held against upstream's format.
- `README.md` says how the repository was written.

## 117. The pin moves to upstream `v0.17.0` (23 December 2026)

Sixty upstream commits past `ea91d220`, up to the release tag `v0.17.0` (`a95836ec`); the owner chose the tag, not the branch's head, which is four commits further and calls itself `0.18.0-SNAPSHOT`. Ten of the sixty touch the x86-64 backend, and this time the move asked for work: the reference compiler was built in two steps as UPSTREAM.md says (7,800,688 bytes; a third build gives the same file), `./build.sh` passed with the sources as they were, and the chain did not: programs with weak references crashed or differed, six unit tests failed, and three of the declared heap differences were gone.

**What upstream changed in the code it writes, and what was done here.** Each was read in upstream's diff and then checked on programs built four ways (upstream, hybrid, `--mir-own`, `--mir-own --mir-opt`: output, exit code, heap counts).

- *The new value is stored before the old one is released* (`f2f1ffc4`). A destructor that runs at the release now finds the new value in the variable, the field or the element. Done the same in every store of a counted value: variables, fields, elements, interface pairs, closures, the record a call returns into a place (the place's old content is parked, the call writes, the parked content is released), `Free`, the copy of a `for … in` over records. Program: `storeorder`.
- *A constructor's arguments are evaluated before the instance is allocated* (`2a834a18`, `40492a73`). An argument that raises leaves no instance behind. The slot that keeps the instance while the constructor runs is opened empty before the arguments, as upstream's is. Program: `ctorargs`.
- *Weak references are boxes in a table of the runtime* (`d7918604`, `5dfaeac0`, `081e6488`). A `[Weak]` place no longer holds the object's address but a box the runtime clears when the object dies. Reading one is `_WeakLoad` (an object, kept to the statement's end) or `_WeakLoadIntf` (an interface pair); writing one is `_WeakAssign` or `_WeakAssignIntf`; a test against `nil` reads the box's first word, as upstream's `WeakNilTestOperand` says; a record with a weak field is copied with `_WeakAddRef`, dropped with `_WeakRelease` and cleared with `_WeakClear`; a closure declared `[Weak Self]` loads `Self` on entry. Taken: weak locals and fields of class type, weak fields of interface type, weak fields of records, `[Weak Self]`. Refused: a weak module-level or static variable, a weak local of interface type, an assignment to a weak or unretained variable that is not a field. Programs: `weakloc`, `weakrec`, `weakintf`, `weakcap`, `weakself` (all from before the move, now the same again) and `weakchain` (new).
- *`[Unretained]` and `[Weak]` module-level and static variables are not released at exit* (`88717c9a`, `b8dbfdb8`). The plans of the teardown skip them.
- *The references a `raise` holds are released before the exception is sent* (`ef0b6c22`). This project already did that; upstream's build now frees what blaise-mir's freed, and `raisetmp` left `tests/heap-differences.txt`.
- *A closure a call returns, assigned to a closure field*, is no longer leaked by upstream (the store order above): `closurefld` and `closureret` left the list too.
- *`ClassName` and `ClassType` of a class reference* (`f5d74dd4`): left refused (`ClassName of something that is not an object`).
- *A `[Weak]` local is described to the debugger as a weak reference* (`770a4128`). The facts handed to upstream's OPDF writer say so, but for a weak local a closure captures, which upstream does not mark either.

**Found on the way, in this project.**

- A record a call returned into a temporary was left filled when an exception was caught further on in the routine, and the `Result` of a closure was not known to the unwinder: both leaked what they held when the routine went on after a `try`. The temporaries are now emptied where the handler begins, the closure's `Result` is a slot the unwinder releases, and the temporaries are released during an unwind in the order upstream releases them (they are laid before the locals, in the order they are made). Programs: `unwindres`, `unwindorder`, both reduced from upstream's new tests.
- `C.Create(...)` through a variable of class-reference type was refused the second time it was met in a routine (`call through a metaclass`): a flag left set by the first. Corrected; `ctorargs` has two.

**One more leak of upstream's, old and new.** The string a call returned, given as the index of an indexed property (`L[Name()] := V`, `X := L[Name()]`), is never released by upstream's code, at `ea91d220` and at `v0.17.0` alike; blaise-mir releases it, and did before this move, but no test program had the form. `tests/programs/propstr.pas`, 2 blocks, declared in `tests/heap-differences.txt`; a row in UPSTREAM.md.

**The compiler's heap count, and the weak table.** `check.sh --self` requires the Blaise compiler built in hybrid mode to allocate exactly as many blocks as upstream's build when it compiles a program. It no longer did: 554,129 against 554,136 small blocks in one run of the chain. The call sites of the blocks were traced under gdb in both builds: the only difference is in the runtime's own table of weak references (the symbol table's scopes point at their parents with a `[Weak]` field). That table is split in stripes by a hash of the object's address, each stripe with its own buckets and its own spare boxes; the two builds free different blocks (blaise-mir frees what upstream leaks), so their objects lie at different addresses and fill the stripes differently: in the traced run 62 blocks against 59, in the last chain 60 against 52 (plain) and 61 against 66 (optimised); upstream's own build does not take the same number twice. Every other call site allocates the same number. The check now counts those blocks apart (`tests/weakallocs.sh`: gdb breakpoints on the two calls to the allocator inside `WeakReady` and `WeakBoxFor`) and requires equality of the rest. What this gives up: a block the generated code would wrongly make the weak table allocate is no longer seen by this one check; the test programs with weak references are still compared block for block, since nothing in them is freed differently.

**The unit tests.** Six expected texts changed with the store order and the constructor's slot; they were rewritten from the new output after reading each difference (release after store, the slot cleared before the allocation).

**Checked.** The chain plain and with `BLAISE_MIR_OPT=1`: every one of the thirteen steps ends with 0 and no line says `FAIL`, in both (63 lines `ok` each when every line of every step is kept; the 46 of the earlier sections were counted on the last fourteen lines of each step). One step was run twice: the first `debug.sh` of each chain failed on the session of `weakchain`, added that hour (its `Result` is an interface, which upstream describes with no type: an item of the list in DEBUGGER.md); the program was put among the sessions left out and `debug.sh` alone was run again, plain and optimised, the rest of the chain not. 196 programs, 142 debugger sessions compared and 54 left out; the compiler: 4547 routines through the IR, none kept; the standard library's tests: 1241; the compiler's tests: 6642, the one failure upstream's build has too.

**Upstream's new test programs.** The programs in the tests added or changed between the two pins were taken out of the diff (166 of them) and built four ways.

- Programs of one file, 141. 63 are the same in the four builds. 53 are the same in hybrid mode and stop in `--mir-own`, each naming the routine and the form: assignments to module-level, weak or unretained variables, weak fields in forms not taken (a weak field of a generic record, a weak interface local), the `ClassCreate` built-in, `ClassName` of a class reference, a `for … in` into something that is not a local. 20 upstream's compiler does not build alone: tests of errors, fragments, programs that need another test's units. 5 differ: one by the index string above, in the heap counts only; four start threads, print the same in the four builds, and their heap counts cannot be compared (they change from run to run of the same binary, and gdb stops upstream's build of one of them with an illegal-instruction signal).
- Programs of several units, 25: 5 the same in the four builds, 16 the same in hybrid mode and stopped in `--mir-own`, 4 not built by upstream alone.
- Two of them showed defects of this project, corrected above before the count was taken: a weak module-level interface variable read without the runtime (now refused), and the unwind leaks.

**The four projects.** Built again from nothing by `pasbuild` with upstream's compiler of this pin (the copies of BlaiseUI, hexagram, basedb and PasBuild made for section 115), then the same 65 compiler runs with blaise-mir plain and optimised. The first run stopped 29 of the 65 in `--mir-own`: the weak fields the projects use were reached in two forms the new lowering refused, a weak field of an object a call returned (`FSlots[I].Receiver <> nil`) and an interface field of the object a weak field names (`FApp.Platform.Name()`, `Sink := FKeyboardFocus.FSink`). Both are taken now: a chain of fields in which the only code that runs is the runtime's read of a weak place is treated as a chain of fields, each weak read keeping its object to the statement's end. Program: `weakchain`. After that: 65 of 65 plain and optimised, no routine refused; the ten test runners that need no display print what upstream's builds print. BlaiseUI's own tests were not run (they need the user at the screen).

One of the ten, hexagram's `ui` runner, sometimes ends with a segmentation fault instead of `OK (307 tests)`, **in upstream's build as in blaise-mir's**: two of three runs of upstream's build while the chain was loading the machine, and runs of blaise-mir's build the same. Under gdb, upstream's build: a `TGitJob` thread calls `InvokeLater` on a headless platform whose memory is no longer there. Whether this happened at the pin before is not known: the runs recorded in section 115 all passed, on a quieter machine. It is not looked into further here; it is the project's or upstream's, not this code generator's.

**The compile test outside the repository** stays at its commit (it does not follow the pin): its seven programs build with upstream's compiler of this pin and with `--mir-own`, and its own checks pass on both builds (200 tests, 92 and 213 checks, the generated units the same as the repository's).

The figures at this pin (`tools/measure.sh 3`, idle machine; the four projects from the run above):

| | upstream | `--mir-own` | `--mir-own --mir-opt` |
|---|---|---|---|
| Blaise compiler, code | 5,962,320 | 7,153,542 | 4,344,231 |
| Blaise compiler, instructions | 1,355,048 | 1,646,929 | 874,572 |
| blaise-mir, code | 7,463,439 | 9,048,742 | 5,482,871 |
| four other Blaise projects (65 programs), code | 106,408,516 | 107,798,844 | 73,917,422 |
| compiling the compiler (best of 3) | 26.6 s | 18.8 s | 17.1 s |

The three compilers write the same compiler. Upstream's own build takes 4.5 s more than at `ea91d220` to compile the compiler (22.1 s then); blaise-mir's builds 1.5 s and 1.1 s more. Why was not looked into; the compiler compiled is larger too. The test runners of the four projects were not timed again.

**Not done.** The forms of weak references listed as refused. The times of the projects' test runners.

**Added the same day.** The six new programs were missing from the list of `tests/check.sh`, so the hybrid heap check had not run them (the other checks had). They are in it now: `check.sh --self` alone, plain and optimised, passes with 140 programs.

**BlaiseUI's tests, run afterwards with the user at the screen.** The fourteen test runners, each built by upstream `v0.17.0`, by blaise-mir and by blaise-mir optimised. Twelve pass and print the same in the three builds (717 tests). `platform-wayland` fails `TestKeymapLoadedThroughXkb` in the three builds alike, as in section 115. `platform-x11` fails in the three builds, and how many of its tests fail follows the state of the desktop, not the build: in the first run upstream's and blaise-mir's plain build failed `TestPointerInputThroughXTest` alone and the optimised one `TestKeyboardInputThroughXTest` too (typed text expected `aA`, got nothing); in three runs straight after, the three builds failed the same three tests each time. Which window had the keyboard was not controlled.

**Why `platform-x11` fails in this desktop session, read afterwards.** The session is KDE on Wayland and the runner talks to Xwayland; the compositor's configuration lets a program named `TestRunner` send XTEST input without asking, and that input then acts on the whole desktop. The tests send the pointer to fixed points of the screen, (50, 40) and (60, 60), click there and type; their window is 200 by 120 and the compositor is set to open windows at the centre. Read from the test's source and from the session's settings: the pointer never reaches the window, and the keys go to whichever window has the keyboard after the click. That fits the three failures and their changing number; where the window really opens during a run was not observed. The runs therefore typed into the user's session, and the tests were not run again there. An X server of their own (Xvfb, no window manager) is what the tests are written for; none is installed on this machine.

**`platform-x11` on an X server of its own.** With Xvfb installed (`Xvfb :99`, no window manager, the runner started with `DISPLAY=:99`, no `WAYLAND_DISPLAY` and a session bus of its own from `dbus-run-session`): `OK (18 tests)`, none ignored, in upstream's build, blaise-mir's and blaise-mir's optimised, three runs of three. The three failures above were the desktop session's, as read. `platform-wayland` was not run again.

**`platform-wayland`, the one more roundtrip of section 115 again.** Under gdb, a breakpoint where `TestKeymapLoadedThroughXkb` asks whether there is a keyboard calls the connection's `Roundtrip` once more: `OK (7 tests)` in upstream's build, blaise-mir's and blaise-mir's optimised, three runs of three each. The same breakpoints without the call: the failure, three runs of three (upstream's build), so it is the roundtrip and not the debugger's delay. Without gdb: the one failure, as before.

**Reported to BlaiseUI.** The two findings on BlaiseUI's tests in a KDE Wayland session (the keymap asked one roundtrip too early in `platform-wayland`; the XTEST tests of `platform-x11` acting on the real desktop under Xwayland), with the checks made here (the extra roundtrip under gdb and its control, the runs on Xvfb), were sent by the owner on 23 December 2026 as [issue 6 of BlaiseUI](https://github.com/graemeg/BlaiseUI/issues/6). They concern that project's tests, not the compiler nor this code generator: both fail the same in upstream's own build.
