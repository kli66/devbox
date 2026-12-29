#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import runpy

select = runpy.run_path('files/system/usr/libexec/devbox-btrfs-scrub')['scrub_targets']

def mount(path, uuid, mode, device='/dev/a'):
    return dict(fstype='btrfs', uuid=uuid, source=device, target=path, options=mode + ',relatime')

assert not list(select([dict(fstype='overlay')]))
mounts = [
    mount('/sysroot', 'one', 'ro'),
    mount('/var', 'one', 'rw', '/dev/b'),
    mount('/var/home', 'one', 'rw'),
    mount('/data backup', 'two', 'ro', '/dev/c'),
    mount('/other', None, 'rw', '/dev/d'),
    mount('/other/subvolume', None, 'ro', '/dev/d'),
]
assert list(select(mounts)) == [('/var', False), ('/data backup', True), ('/other', False)]
PY
echo 'check-btrfs-scrub: OK'
