#!/bin/sh
# Inject publication failures without touching the actual home or changing PATH.
set -eu
cd "$(dirname "$0")/.."
if ! command -v python3 >/dev/null; then
  echo 'skip settings fault injection needs python3'
  exit 0
fi
python3 -B - <<'PY'
import stat
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
from lib import settings

with TemporaryDirectory() as tmp:
    path = Path(tmp) / 'settings'
    path.write_bytes(b'original')
    original = settings.snapshot(path)
    # Simulate a short write discovered only when the file is read back.
    read_bytes = Path.read_bytes
    for damaged in (b'original', b'new'):
        def short_read(file):
            content = read_bytes(file)
            if file != path and content == damaged:
                return content[:-1]
            return content

        with patch.object(Path, 'read_bytes', short_read):
            try:
                settings.publish(path, original, b'new', 'fault')
            except ValueError:
                pass
            else:
                raise AssertionError('published unverified bytes')
        assert path.read_bytes() == b'original'
        assert list(path.parent.iterdir()) == [path], 'unverified backup or staging file left behind'
    print("ok   HOME-01: no partial backup or replacement after a failed read-back")

    for operation in ('os.link', 'os.replace'):
        with patch(operation, side_effect=OSError):
            try:
                settings.publish(path, original, b'new', 'stamp')
            except OSError:
                pass
            else:
                raise AssertionError(operation)
        assert path.read_bytes() == b'original'
    backup = path.with_name('settings.stamp.bak')
    assert backup.read_bytes() == b'original'
    assert stat.S_IMODE(backup.stat().st_mode) == 0o600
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
