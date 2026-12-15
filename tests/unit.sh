#!/bin/sh
# Builds and runs the unit tests with the pinned upstream compiler.
set -e
cd "$(dirname "$0")/.."
UP=upstream/compiler
mkdir -p target/test
"$UP/target/blaise" --source src/test/pascal/TestRunner.pas --output target/test/TestRunner \
  --no-incremental \
  --unit-path src/test/pascal \
  --unit-path src/main/pascal \
  --unit-path "$UP/src/main/pascal" \
  --unit-path upstream/stdlib/src/main/pascal
target/test/TestRunner "$@"
