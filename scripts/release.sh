#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
version=$(sh scripts/version.sh)
if [ "${1:-}" != "$version" ]; then
  echo "Commit VERSION first, then run just release $version" >&2
  exit 1
fi
if [ "$(git branch --show-current)" != main ] || [ -n "$(git status --porcelain)" ]; then
  echo "Start from a clean main branch" >&2
  exit 1
fi
commit=$(git rev-parse HEAD)
remote=$(git ls-remote --exit-code origin refs/heads/main)
if [ "$commit" != "${remote%%[[:space:]]*}" ]; then
  echo "Local main and origin/main must match" >&2
  exit 1
fi
tag="v$version"
tags=$(git ls-remote origin "refs/tags/$tag")
if git show-ref --verify --quiet "refs/tags/$tag" || [ -n "$tags" ]; then
  echo "$tag already exists" >&2
  exit 1
fi
releases=$(gh api --paginate 'repos/{owner}/{repo}/releases' --jq '.[].tag_name')
if printf '%s\n' "$releases" | grep -Fxq "$tag"; then
  echo "A release or draft already exists for $tag" >&2
  exit 1
fi
git tag -a "$tag" "$commit" -m "edit $version"
git push origin "refs/tags/$tag"
echo "Check the Draft release workflow for $tag. Publication is manual."
