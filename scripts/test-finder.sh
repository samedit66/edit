#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${GITHUB_ACTIONS:-} != true || ${RUNNER_ENVIRONMENT:-} != github-hosted || ${RUNNER_OS:-} != macOS ]]; then
  echo "This test changes Launch Services on a disposable GitHub-hosted Mac only." >&2
  exit 1
fi

work=$(mktemp -d "$RUNNER_TEMP/finder.XXXXXXXX")
register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
case "$1" in
  baseline) ;;
  editors|explicit)
    for cask in visual-studio-code zed; do
      brew list --cask "$cask" >/dev/null 2>&1 || brew install --cask "$cask"
    done
    "$register" -f "/Applications/Visual Studio Code.app"
    "$register" -f /Applications/Zed.app
    ;;
  *) exit 2 ;;
esac
swiftc scripts/test-finder.swift -o "$work/check"
"$work/check" before "$work" "$1"
scripts/build-app.sh
test ! -e /Applications/edit.app
ditto .build/edit.app /Applications/edit.app
"$register" -f /Applications/edit.app
"$work/check" after "$work" "$1" | tee -a "$GITHUB_STEP_SUMMARY"
