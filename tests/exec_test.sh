#!/bin/sh
# Older sessions may still use the two command prefixes.
set -eu
cd "$(dirname "$0")/.."
exec python3 -B tests/exec_test.py
