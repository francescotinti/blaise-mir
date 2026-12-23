# Debugging a program built by blaise-mir

`--debug-opdf` works in `--mir-own` mode: the program carries the OPDF section that [opdebugger](https://github.com/graemeg/opdebugger)'s `pdr` reads, and nothing of upstream's backend, assembler or linker takes part in the build.

```
blaise-mir --source prog.pas --mir-own --debug-opdf --output prog
pdr ./prog
(pdr) break prog.pas:42
(pdr) run
(pdr) continue
(pdr) callstack
(pdr) locals
(pdr) next
```

Breakpoints by line and by routine, the call stack, `next`, `step`, `finish`, `locals`, `globals`, `print` and the place of a raised exception work as on upstream's build of the same program.

## How it is made

The section is written by upstream's own writer (`uDebugOPDF`, used unmodified as a library). Types, globals and constants it takes from the declarations, as it does for upstream. What a code generator must tell it — where each routine begins and ends, the address of each statement, where each variable is in the frame — blaise-mir tells it from its own code:

- the lowering puts an IR instruction `line` before every statement, with the line and the column; the emitter turns it into a label;
- the lowering names, for every variable of the source, the IR register or the frame slot that holds it; the emitter gives each such register a frame cell of its own for the whole routine and reports the offsets;
- as upstream does when it builds for a debugger, no variable lives in a machine register, and the copy that gives a variable its first value is kept.

The routines are written in the module in upstream's order (methods, instances of generic types, the other routines; a nested routine before its parent; cleanups after the program's body). The order matters to `pdr`: asked for the line of an address that is on no statement — a routine's first instructions, at a breakpoint on its name — it answers with the nearest line below, which in upstream's order is a line of the same file.

## What is checked

`tests/debug.sh`, for each of the 196 test programs, built here and by upstream:

- the image is the one upstream's linker writes from the same objects, `.opdf` included;
- the routines are in upstream's order;
- the debug records are upstream's, positions aside, with the differences listed below;
- `pdr` prints the same for the two builds, given a breakpoint on the first line of each routine and, at each stop, the stack, the variables and two lines further: 142 programs. The other 54 are not compared, each for a reason the script states; most of them because of the differences below.

The Blaise compiler built this way (4376 routines) has upstream's records and routine order too, and a session inside its lexer prints the same.

## Differences from upstream's debug information

Where upstream's description of a variable is wrong or missing, blaise-mir does not reproduce it. **A green `tests/debug.sh` therefore does not mean "identical to upstream"**: it means identical but for this list. Each item was seen on the test programs; the example names one.

| # | Case | Upstream | blaise-mir | Example |
|---|---|---|---|---|
| 1 | `Result` returned through a hidden address (records over 16 bytes, fixed arrays, interfaces, large sets) | untyped; `pdr` prints `Result = @0x…` or `type not found` | typed, reached through the address; `pdr` prints the fields | `recresults`: `Result = TBig { A: 10, B: 0, C: 0 }` |
| 2 | A variable a nested routine reaches two levels out | untyped; `pdr` prints an address | typed | `nested`: `Total = 5` against `Total = @0x…` |
| 3 | A `var`/`out` parameter of the parent, reached by a nested routine | described twice: once typed, once untyped with a stray value | described once, typed | `nestedref`: no second `ACount = 4482560` |
| 4 | `Self` in a method of a record | the frame is read as if it were the record: stray values | reached through the address the method is handed | `recmethods`: `Self = TCnt { FA: 5, FB: 10, FTag: 7 }` |
| 5 | A routine written in assembly (`assembler; nostackframe`) | arguments and `Result` placed in a frame the routine does not have | name, extent and first line only; no variables | `asmproc` |
| 6 | A variable declared in a block and shared with a closure | the frame's copy, which nothing uses, and the raw capture address beside it | the shared variable; before the block is entered `pdr` reports a read error for it | `blockvars` |
| 7 | A record or fixed array passed by value | described in the routine's own copy | described through the address of the copy the routine works on; `pdr` prints the same value | `recarr2` |
| 8 | A small record `Result` before its first assignment | not cleared: stray values | cleared | `pairresult` |
| 9 | Types | — | a type that only items 1 and 2 make visible is described too | the compiler: 3 more type records |
| 10 | The parent's `Result`, used by a nested routine | untyped; `pdr` prints an address | typed | `nestkinds`: `Result = 'p:'` against `Result = @0x…` |

Three things are not differences of description but follow from different code:

- **The line a routine returns to.** In the call stack, the line of an outer frame is where its call comes back to. When the call is the last thing its statement does, that is the next statement's first instruction, and `pdr` shows the next line. Upstream and blaise-mir agree in most places and disagree where one has code after the call and the other has not. `tests/debug.sh` compares the routine names of the outer frames, not their lines; stepping out of a routine can stop one line apart for the same reason.
- **A constructor that raises.** The stack inside the destructor that then runs has different frames in the two builds.
- **`Self` in a `[Weak Self]` closure.** On the closure's first line upstream's build has not yet read `Self` out of its weak box and shows it a line later; blaise-mir's has read it (`weakself`).

A `[Weak]` local is described as a weak reference, as upstream describes it since `v0.17.0`; one a closure captures is not, in either build.

## Not done

- **Hybrid mode** (`--mir`) still describes lines only for the routines blaise-mir replaces, not their variables.

## The leak report

`--debug` works in all three modes. A program built with it lists at exit the objects, strings and dynamic arrays it never gave back, each object with the unit and the line that made it:

```
blaise-mir --source prog.pas --mir-own --debug --output prog
./prog
Blaise leak report:
  4 leak(s) not released:
  - TNode (rc=1) at leaks:20
  ...
```

The tracker is the runtime's (`runtime.arc`), unchanged. What blaise-mir adds is what upstream's backend adds: a call to `_LeakTrackerRegister` after each object is allocated, with the class's name from its type information, the unit's name and the line (for the methods of a generic record, the unit that declares the record, as upstream has it), and `_LeakTrackerEnable` at the start of the program. The report is printed through libc's `__cxa_atexit`, so `--debug` asks for a dynamic link unless `--static` is given, with upstream's note; blaise-mir's own linker does it.

`tests/leak.sh` checks that the 196 test programs and one written for the purpose print the same lines and end the same in the three builds, and that the compiler built with `--debug` reports after a compilation no leak that upstream's, built the same way, does not report (118 lines in both today). Lines are compared sorted: the report walks a table keyed by address, and upstream's own report changes order from run to run.

### Where the report is shorter than upstream's

blaise-mir frees memory that upstream leaks in a few forms ([UPSTREAM.md](UPSTREAM.md#leaks-what-blaise-mir-does)). A program that uses one of them reports fewer leaks here than built by upstream, or none. For the programs listed in `tests/heap-differences.txt` the check therefore asks that the report have no line upstream's lacks, and that everything else be the same.

### One difference in the code, none in the report

Upstream's code never counts a reference on a string the runtime has just made (a concatenation, say) when it uses it at once; the IR counts one and releases it. In `Pointer(S + T)` upstream never frees the string, and the IR does not free it either (the reason is in UPSTREAM.md). The tracker learns of a string when its count goes from 0 to 1: upstream's lost string is never seen by it, ours would be listed. In a `--debug` build the IR therefore calls `_LeakTrackString(S, 0)` at that place, which takes the string out of the tracker. The report is upstream's; the string is leaked in both builds and listed in neither.
