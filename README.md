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

## What exists (stage 0)

- `BlaiseMir.pas`: a driver that runs upstream's loader, semantic analysis, native backend, assembler and linker through their public units (whole-program path).
- `mir.splice.pas`: finds every routine in the assembly upstream generates and can replace the body of one.

```sh
target/blaise-mir --source prog.pas --output prog
target/blaise-mir --source prog.pas --list-routines
target/blaise-mir --source prog.pas --output prog --replace Fib=body.s
```

Not handled yet: a unit as the top source, prebuilt unit objects on the search path, implementation-use cycles between units, targets other than the host.

## Moving the pin

```sh
git -C upstream fetch && git -C upstream checkout origin/master
./build.sh --rebuild-upstream && ./tests/check.sh --self
git -C upstream rev-parse HEAD > upstream.pin
```

Move the pin only when the checks pass.
