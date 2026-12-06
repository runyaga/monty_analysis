#!/usr/bin/env bash
set -uo pipefail

output=$(mktemp -d)
trap 'rm -rf "$output"' EXIT
if [ "$#" -eq 0 ]; then
  set -- dart run tool/check_packages.dart
fi
status=0
"$@" >"$output/stdout" 2>"$output/stderr" || status=$?
cat "$output/stdout"
cat "$output/stderr" >&2
if [ "$status" -eq 69 ]; then
  if grep -q '^BLOCKED_ON_PUBLISH' "$output/stdout" &&
      ! grep -q 'FAILED' "$output/stdout" &&
      [ ! -s "$output/stderr" ]; then
    exit 0
  fi
  exit 1
fi
exit "$status"
