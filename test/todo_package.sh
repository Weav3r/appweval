#!/usr/bin/bash
# Rehearse the package payload and account creation in an empty private root.
set -euo pipefail
[[ $EUID != 0 && $# == 1 && -f $1 ]]
exec /usr/bin/bwrap --unshare-all --die-with-parent --new-session --clearenv \
  --uid 0 --gid 0 --setenv PATH /usr/bin:/bin --setenv LC_ALL C \
  --ro-bind /usr/bin /usr/bin --ro-bind /usr/lib /usr/lib \
  --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib /lib64 \
  --dev /dev --proc /proc --tmpfs /tmp --tmpfs /var --tmpfs /run \
  --ro-bind "$1" /payload --chdir / -- /usr/bin/bash -eu <<'SANDBOX'
mkdir -p /etc/systemd/system /usr/local/libexec /tmp/units
bsdtar -xf /payload --strip-components 3 -C /tmp usr/lib/sysusers.d/appweval-todo.conf
bsdtar -xf /payload etc/systemd/system usr/local/libexec
systemd-sysusers /tmp/appweval-todo.conf
id -nG appweval-reader | grep -qw appweval-policy
cp /usr/lib/systemd/system/{basic,sysinit,shutdown,sockets}.target /tmp/units/
SYSTEMD_UNIT_PATH=/etc/systemd/system:/tmp/units systemd-analyze verify \
  --man=no --recursive-errors=no /etc/systemd/system/appweval-todo-egress.*
python3 -I -B - <<'PY'
import json, subprocess
result = subprocess.run(['/usr/local/libexec/appweval', 'fixture', 'preflight',
                         '--todo', '--host', '--json'], capture_output=True, timeout=5)
report = json.loads(result.stdout)
assert result.returncode == 2 and report['liveAllowed'] is False
checks = report['hostChecks']
assert len(checks) == 13
assert {name for name, value in checks.items() if value != 'ok'} == {
    'policy', 'addressPin', 'trustFile', 'relayAllowRule'}
print('PASS: packaged helpers, nonlogin account, policy group and inactive units; no target approval')
PY
SANDBOX
