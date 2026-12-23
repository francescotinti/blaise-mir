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
cp upstream/compiler/target/blaise /tmp/blaise-old    # the reference compiler of the pin being left
git -C upstream fetch && git -C upstream checkout origin/master    # or a release tag
BOOTSTRAP=/tmp/blaise-old ./build.sh --rebuild-upstream
cp upstream/compiler/target/blaise /tmp/blaise-step1
BOOTSTRAP=/tmp/blaise-step1 ./build.sh --rebuild-upstream   # the new compiler built by itself
# the whole chain of docs/TESTING.md
git -C upstream rev-parse HEAD > upstream.pin
git add upstream upstream.pin
```

Move the pin only when the chain passes.

## Things met in upstream on the way

Nothing below has been reported or sent upstream from this project. They were observed at upstream `4b1f5ce3` or `1d36ee84`; details are in the [design log](DESIGN-LOG.md) at the section given. At `22dca1fc` the rows that have a test program were run again (design log, section 111): the state column says where the result changed; the rows without a program were not looked at again. At `e23fa5c0` and at `ea91d220` the chain ran those programs once more and `tests/heap-differences.txt` did not change (sections 113 and 115). At the current pin, `v0.17.0`, two rows are corrected upstream and one is new (section 117).

| What | Where | State |
|---|---|---|
| A `case` whose selector keeps a temporary alive takes the wrong branch: releasing the temporary overwrites the register holding the selector. | `tests/upstream-bugs/case-selector-temporary.pas`; log §11 | reproducible with the program given |
| An object, a string or a record's field that a call returned and a condition reads (`while Make().N > I do`, `until F().Done`, `if G().Name = S then`) is released where the statement ends in the text, unless the condition is of a few shapes released at once. In a loop the next turn writes over the one before without releasing it: one object leaked per turn. A `Break`, `Continue` or `Exit` out of the statement loses it, and so does an exception when an arm of the `if` contains a `raise`. | log §30, §93; `tests/programs/condheld.pas`, `recjump.pas` | measured (26 blocks in `condheld.pas`); blaise-mir frees it |
| The string produced by `UpCase` or `PChar` applied to a call's result is never released. | log §45–§46, §48 | measured; blaise-mir frees it |
| The string of a subscript whose index runs code, when the string is made on the spot (`(S + T)[F()]`), is never released. | log §90, §93; `tests/programs/subidx.pas` | measured (5 blocks); blaise-mir frees it |
| The selector of a `case` over a string, when a call or a concatenation makes it (`case F() of`, `case A + B of`), is never released: one block leaked each time the statement runs. A selector that is a variable is not affected. | log §91 | **fixed upstream** (`53e66712`): at `22dca1fc` upstream's build of `casestr.pas` frees what blaise-mir's frees |
| A `raise` whose expression reads through the object a call returned (`raise E.Create(List[I].Name)`, `raise E.Create(Make().Name)`) never releases that object: it is kept for the end of a statement the raise never reaches, and the unwinder is told to release nothing from the raise on. | log §92 | **fixed upstream** (`ef0b6c22`): at `v0.17.0` upstream's build of `raisetmp.pas` frees what blaise-mir's frees |
| A list of records written where an open-array parameter is expected (`Draw([P1, P2], 1.5)`) is made as a dynamic array, which is released after the call only when the list is the call's one argument; with other arguments beside it the array is never released. | log §100; `tests/programs/openflt.pas` | measured (2 blocks); blaise-mir frees it |
| The string an inherited method returns (`Exit(inherited Tip(P))`, `S := inherited Name()`) is taken for borrowed: each use takes a reference and the call's own is never given back. One block lost each time. | log §101; `tests/programs/inhstr.pas` | measured (7 blocks); blaise-mir frees it |
| A closure a call returns, assigned to a closure field (`Item.Action := MakeAction(I)`), is written over the field's two words; the environment of the closure the field held is never released. One block lost at each assignment after the first. | log §102; `tests/programs/closurefld.pas`, `closureret.pas` | **no longer at `v0.17.0`**: upstream's builds of the two programs free what blaise-mir's free (which commit did it was not looked for) |
| The string a call returned, given as the index of an indexed property (`L[Name()] := V`, `X := L[Name()]`), is never released. Seen at `ea91d220` and at `v0.17.0`. | log §117; `tests/programs/propstr.pas` | measured (2 blocks); blaise-mir frees it |
| A property's virtual getter is called directly, not through the method table, when the property's class is declared in a unit the reading unit does not use itself: an override in a descendant is not reached. | log §101; `tests/units/propunit.pas` | read in the generated code and seen running; **blaise-mir does the same** |
| `P^ = Value` on two closures compares the addresses of the two variables, so `TList<T>.IndexOf` never finds a closure. | log §101; `tests/programs/closlist.pas` | read in the generated code and seen running; **blaise-mir does the same** |
| A closure a call returns, passed straight on as the argument of a call through a closure (`P(Get(I))`: `ForEach`, `Any`, `All`, `Where` of a `TList` of closures), goes as its first word where the address of its two words is expected, and its environment is never released. | log §101 | seen: upstream's build of a program calling `ForEach` on such a list ends with a segmentation fault; not covered by a test |
| A string or an object a call returned and `Pointer(...)` takes as an address is never released. | log §90; `tests/programs/strpointers.pas` | measured; **blaise-mir leaks it too**, see below |
| A routine works on a copy of a `const` record parameter, made bit by bit at entry with no reference taken on what the record holds. If the caller passes the same variable as an `out` or `var` parameter beside it (`H.Back(L, L)`) and the routine assigns to that one, the strings and objects the copy still points at are released under it. | log §94; `tests/programs/constrec.pas` | read in the generated code; **not seen to fail** (the strings of the program met were constants); blaise-mir's copy takes references of its own |
| The internal assembler copies and clears a `TParsedLine` record (three operands) for every line; about 30% of the compiler's self-compile time went to such copies in one sampling. | log §41 | a performance observation from one measurement, not a defect |
| Class references are compared at 32 bits (`cmpl`); with addresses above 4 GB two classes could compare equal. | log §50 | **not verified**; a reading of the generated code only |

### Leaks: what blaise-mir does

Until 17 December 2026 the IR leaked wherever upstream leaks, on purpose, so that the heap counts of the two builds could be compared for equality. It no longer does: a program built by blaise-mir frees these blocks. The consequences, all intended:

- **Heap counts differ** in the programs that use these forms. `tests/heap-differences.txt` lists them one by one with the number of blocks; the checks require exactly that number, and equality everywhere else.
- **A destructor runs** where upstream never runs it, since the object is now released. A program that prints from a destructor prints more.
- **The leak report of `--debug`** is shorter than upstream's for such a program, never longer.
- **When each temporary is released:** one a condition holds, as soon as the condition's value is known; the string of `PChar` and of a subscript, when the statement ends; the string of `UpCase`, once the character is read; the selector of a `case`, once the branch is chosen; what a `raise` read through, before the exception is sent; the closure a field held, once the field has the one a call returned (these two as upstream does since `v0.17.0`); the string given as a property's index, when the statement ends.

One leak is still reproduced: `Pointer(F())`. The pointer is all that is left of the value, and a program may keep it and use it after the statement (a list of raw pointers to objects, say): releasing at the statement's end would turn upstream's leak into a dangling pointer. It is left as upstream has it, by decision (18 December 2026): what the cast should mean is a question for the language, not for this code generator.

In hybrid mode a routine the lowering refuses keeps upstream's body, leaks included.

## If any of this is offered upstream

Upstream's `CONTRIBUTING.adoc` asks for discussion before code, pull requests under 1,500 lines, and `Assisted-by:` rather than `Co-Authored-By:` for AI assistance. The commits in this repository end with `Assisted-by: Claude:claude-fable-5-2`, as upstream's `docs/coding-assistants.adoc` asks; those made before 19 December 2026 carried a `Co-Authored-By:` line and were reworded that day, which changed every commit hash. None carries a `Signed-off-by` line: that is the owner's to add, after reading the commit. The source files do not begin with upstream's licence header but with one of their own.
