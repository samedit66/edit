#!/bin/sh
set -eu
version=$(cat VERSION)
case "$version" in
  *[!0-9.]*) echo "Invalid characters in VERSION" >&2; exit 1 ;;
esac
echo "$version" | grep -Eq '^[1-9][0-9]{3}\.([1-9]|1[0-2])\.(0|[1-9][0-9]?)$' || {
  echo "Expected YYYY.M.PATCH in VERSION (month 1-12, patch 0-99, no leading zeros)" >&2
  exit 1
}
echo "$version"
