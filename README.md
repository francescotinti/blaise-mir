# blaise-mir

An independent code generator, assembler and linker for the [Blaise](https://github.com/graemeg/blaise) Object Pascal compiler, built around a mid-level IR.

It uses Blaise's own front end (lexer, parser, semantic analysis, unit loader), runtime and standard library **as they are**: the Blaise repository is a git submodule in `upstream/` and no file in it is ever edited. Everything after semantic analysis is written here.

```
Pascal source ─▶ Blaise front end ─▶ IR ─▶ x86-64 assembly ─▶ object ─▶ executable
                 (upstream, unmodified)   └────────────── blaise-mir ──────────────┘
```

## Status

Target: **Linux x86-64**. With `--mir-own`, upstream generates no code and no data, and does not assemble or link:

- every routine of every test program, of the Blaise compiler itself and of both upstream test suites goes through the IR;
- the object file is byte-identical to the one upstream's assembler writes from the same text;
- the executable (static, or dynamic against libc) is byte-identical to the one upstream's linker writes from the same objects;
- the runtime is compiled by blaise-mir;
- blaise-mir compiles itself to a fixed point, with no upstream binary in reach;
- the Blaise compiler built this way rebuilds itself byte-identically to upstream's own build.

Five projects from outside this repository build this way too, and their tests print what upstream's builds print. A construct that has not been checked against upstream is refused by name rather than approximated; see [docs/STATUS.md](docs/STATUS.md).

Programs built this way can be debugged with `pdr` (`--debug-opdf`, see [docs/DEBUGGER.md](docs/DEBUGGER.md)).

The leak report of `--debug` works too. Not done: arm64, macOS, Windows. See [docs/STATUS.md](docs/STATUS.md).

## Size and speed

Off by default, `--mir-opt` turns the optimiser on. Measured against upstream's own build of the same program (processor time, best of several runs); the compiler's rows at upstream `v0.17.0`, the test runners' at `ea91d220`:

| program | `--mir-own` | `--mir-own --mir-opt` |
|---|---|---|
| the Blaise compiler, code size | 20% larger | 27% smaller |
| the Blaise compiler compiling itself | 29% less time | 36% less time |
| hexagram's `ui` tests (56.8 s in upstream's build) | 12% less time | 24% less time |
| hexagram's `lang` tests (0.8 s) | 15% less time | 21% less time |
| hexagram's `spikes` tests (5.0 s) | 1% more time | 3% more time |
| PasBuild's and basedb's tests (under 0.4 s) | the same | the same |

These are few programs, and test runners rather than workloads; the figures and their limits are in the [design log](docs/DESIGN-LOG.md), sections 115 and 117.

## Quick start

Needs `pasbuild` and a Blaise compiler binary for the first build.

```sh
git submodule update --init
BOOTSTRAP=/path/to/blaise ./build.sh          # BOOTSTRAP only for the first build

target/blaise-mir --source prog.pas --output prog --mir-own
./prog
```

## How it is checked

Upstream is the oracle. Every check compares against it: same program output, same number of heap blocks allocated and freed (but for memory upstream leaks and blaise-mir frees, declared case by case), same bytes where bytes can be compared.

```sh
./tests/unit.sh && ./tests/check.sh --self    # a few minutes
./tests/selfhost.sh                           # blaise-mir builds itself
```

The full list is in [docs/TESTING.md](docs/TESTING.md).

## Documentation

| | |
|---|---|
| [docs/STATUS.md](docs/STATUS.md) | what works, what does not, known differences from upstream |
| [docs/USAGE.md](docs/USAGE.md) | building, modes, every command-line option |
| [docs/DEBUGGER.md](docs/DEBUGGER.md) | debugging with `pdr`, and where the debug information differs from upstream's |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | the pipeline and the source units |
| [docs/TESTING.md](docs/TESTING.md) | each check and what it proves |
| [docs/UPSTREAM.md](docs/UPSTREAM.md) | what ties this to upstream's internals, moving the pin, defects met in upstream |
| [docs/DESIGN-LOG.md](docs/DESIGN-LOG.md) | the full working log: decisions, measurements, dead ends |

## How this was written

The code, the tests and the documentation were written with an AI coding assistant (Claude Code), directed by the repository's owner. The commits say so with an `Assisted-by:` trailer, as upstream's [coding-assistants.adoc](https://github.com/graemeg/blaise/blob/master/docs/coding-assistants.adoc) asks. Nothing in this repository has been submitted to Blaise.

## License

Apache-2.0 WITH Swift-exception, the license Blaise's author chose for Blaise: see [LICENSE](LICENSE) and [NOTICE](NOTICE). Blaise is Copyright (c) 2026 Graeme Geldenhuys and contributors.
