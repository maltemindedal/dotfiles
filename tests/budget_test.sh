#!/bin/sh
set -eu
if ! command -v python3 >/dev/null; then
  echo 'skip dotfiles budget needs python3'
  exit 0
fi
cd "$(dirname "$0")/.."
exec python3 -B tests/budget_test.py
