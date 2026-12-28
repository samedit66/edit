#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
revision=895b3a65d0d823dbd0acf2bc402376381995d1b1
build="$PWD/.build/editorconfig-ctest"
suite="$build/core-test-$revision"
mkdir -p "$build"
if [ ! -d "$suite/.git" ]; then
  git init -q "$suite"
fi
if ! git -C "$suite" rev-parse --verify HEAD >/dev/null 2>&1; then
  git -C "$suite" fetch --depth 1 https://github.com/editorconfig/editorconfig-core-test.git "$revision"
  git -C "$suite" checkout -q --detach FETCH_HEAD
fi
test "$(git -C "$suite" rev-parse HEAD)" = "$revision" || {
  echo "Expected editorconfig-core-test $revision in $suite" >&2
  exit 1
}
swiftc Sources/edit/EditorConfigGlob.swift Sources/edit/EditorConfigResolver.swift \
  Tests/EditorConfigCore/main.swift -o "$build/editorconfig"
cmake -S "$suite" -B "$build/tests-$revision" -DEDITORCONFIG_CMD="$build/editorconfig"
ctest --test-dir "$build/tests-$revision" --output-on-failure
