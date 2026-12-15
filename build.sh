#!/bin/sh
# Builds the pinned upstream compiler, then blaise-mir with it.
# BOOTSTRAP names the Blaise binary that compiles the upstream compiler
# (a release, or a previous build); it is needed only when
# upstream/compiler/target/blaise does not exist yet.
set -e
cd "$(dirname "$0")"
UP=upstream/compiler
if [ ! -x "$UP/target/blaise" ] || [ "$1" = "--rebuild-upstream" ]; then
  : "${BOOTSTRAP:?set BOOTSTRAP to a Blaise compiler binary}"
  (cd upstream && pasbuild compile -m blaise-compiler --compiler "$BOOTSTRAP")
fi
mkdir -p target
cat > target/blaise.cfg <<EOF
# Written by build.sh.  Paths are relative to this file.
unit-path=../upstream/stdlib/src/main/pascal
rtl-src=../upstream/compiler/src/main/pascal
EOF
"$UP/target/blaise" --source src/main/pascal/BlaiseMir.pas --output target/blaise-mir \
  --no-incremental \
  --unit-path src/main/pascal \
  --unit-path "$UP/src/main/pascal" \
  --unit-path upstream/stdlib/src/main/pascal
echo "built target/blaise-mir against upstream $(git -C upstream rev-parse --short HEAD)"
