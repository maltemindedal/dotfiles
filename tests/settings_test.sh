#!/bin/sh
# Inject publication failures without touching the actual home or changing PATH.
set -eu
cd "$(dirname "$0")/.."
if ! command -v python3 >/dev/null; then
  echo 'skip settings fault injection needs python3'
  exit 0
fi
python3 -B - <<'PY'
import os
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
from lib import settings

with TemporaryDirectory() as tmp:
    path = Path(tmp) / 'settings'
    path.write_bytes(b'original')
    original = settings.snapshot(path)
    real_open = os.open

    def fail_backup(name, *args):
        if str(name).endswith(".bak"):
            raise OSError
        return real_open(name, *args)

    for operation, failure in [('os.open', fail_backup), ('os.replace', OSError)]:
        with patch(operation, side_effect=failure):
            try:
                settings.publish(path, original, b'new', 'stamp')
            except OSError:
                pass
            else:
                raise AssertionError(operation)
        assert path.read_bytes() == b'original'
    backup = path.with_name('settings.stamp.bak')
    assert backup.read_bytes() == b'original'
    path.write_bytes(b'concurrent edit')
    try:
        settings.publish(path, original, b'new', 'stamp')
    except ValueError:
        pass
    else:
        raise AssertionError('stale plan')
    assert path.read_bytes() == b'concurrent edit'
    settings.publish(path, settings.snapshot(path), b'new', 'stamp')
    assert path.read_bytes() == b'new'
    path.write_bytes(backup.read_bytes())
    assert path.read_bytes() == b'original'
    assert all(p == path or p.suffix == '.bak' for p in path.parent.iterdir())
    assert not settings.same([True], [1])
    print("ok   HOME-01: failure, stale plan, backup collision and restore")
PY
