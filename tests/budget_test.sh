#!/bin/sh
set -eu
if ! command -v python3 >/dev/null || ! python3 -c 'import sys; sys.exit(sys.version_info < (3, 9))'; then
  echo 'dotfiles budget tests require Python 3.9 or later' >&2
  exit 1
fi
cd "$(dirname "$0")/.."
exec python3 -B tests/budget_test.py
