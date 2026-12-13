#!/usr/bin/bash
# This test never mounts the host's /etc, /run, /var, HOME or Docker socket.
set -euo pipefail
dart compile exe tools/todo_destination.dart -o .dart_tool/todo-destination
exec /usr/bin/bwrap --unshare-all --die-with-parent --new-session --clearenv \
  --uid 0 --gid 0 --cap-add CAP_NET_BIND_SERVICE --setenv PATH /usr/bin:/bin --setenv LC_ALL C \
  --ro-bind /usr/bin /usr/bin --ro-bind /usr/lib /usr/lib \
  --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib /lib64 \
  --dev /dev --proc /proc --tmpfs /tmp --tmpfs /var --tmpfs /run \
  --dir /etc/appweval --dir /usr/local/libexec \
  --ro-bind "$PWD/.dart_tool/appweval" /usr/local/libexec/appweval \
  --ro-bind "$PWD/tools/seal-todo-key" /usr/local/libexec/seal-todo-key \
  --ro-bind /usr/include /usr/include \
  --ro-bind "$PWD/test/appweval-todo-test.service" /appweval-todo-test.service \
  --ro-bind "$PWD/test/todo_socket_filter.c" /filter.c \
  --ro-bind "$PWD/test/todo_consumer.py" /usr/local/libexec/todo-test-reader.py \
  --ro-bind "$PWD/tools/todo_transport.py" /usr/local/libexec/todo_transport.py \
  --ro-bind "$PWD/tools/todo_relay.py" /usr/local/libexec/todo_relay.py \
  --ro-bind "$PWD/.dart_tool/todo-destination" /usr/local/libexec/todo-destination \
  --ro-bind "$PWD/tools/appweval-todo-egress.socket" /tmp/units/appweval-todo-egress.socket \
  --ro-bind "$PWD/tools/appweval-todo-egress.service" /tmp/units/appweval-todo-egress.service \
  --ro-bind "$PWD/test/todo_peer.py" /peer.py \
  --ro-bind "$PWD/test/todo_host.py" /host.py \
  --ro-bind "$PWD/docs/todo-host" /templates \
  --chdir / -- /usr/bin/bash -eu <<'SANDBOX'
ulimit -c 0
mkdir -p /var/lib/systemd /run/todo-test /run/appweval-todo-egress
printf '127.0.0.1 todo-lab.invalid\n' >/etc/appweval-todo.hosts
printf 'hosts: files\n' >/etc/nsswitch.conf
# The synthetic root remaps ownership of unrelated distribution unit aliases.
cp /usr/lib/systemd/system/{basic,sysinit,shutdown,sockets}.target /tmp/units/
SYSTEMD_UNIT_PATH=/tmp/units systemd-analyze verify --man=no --recursive-errors=no \
  /appweval-todo-test.service /tmp/units/appweval-todo-egress.*
gcc -Wall -Wextra -Werror /filter.c -lseccomp -o /tmp/socket-filter
for name in test unrelated wrong; do
  host=todo-lab.invalid
  if [[ $name == wrong ]]; then host=wrong.invalid; fi
  openssl req -x509 -newkey rsa:2048 -nodes -days 1 -config /dev/null -subj /CN=localhost \
    -addext subjectAltName=DNS:$host -keyout /tmp/$name.key -out /tmp/$name.crt 2>/dev/null
done
cp /tmp/test.crt /etc/appweval/todo-ca.pem
printf '%s\n' 11111111111111111111111111111111 >/etc/machine-id
/usr/bin/python3 - <<'PY'
import errno, hashlib, json, os, pathlib, pty, secrets, signal, subprocess
from peer import exercise
from host import verify_host
signal.alarm(40)
program = '/usr/local/libexec/seal-todo-key'
policy = pathlib.Path('/etc/appweval/targets.yaml')
envelope = pathlib.Path('/run/appweval-todo-rows.cred')
canary = secrets.token_hex(32).encode()

def invoke(success=False, args=(), change_policy=False):
    pid, fd = pty.fork()
    if pid == 0:
        os.execv(program, [program, *args])
    output = b''
    sent = False
    try:
        while True:
            try:
                chunk = os.read(fd,4096)
            except OSError as error:
                if error.errno != errno.EIO: raise
                break
            if not chunk: break
            output += chunk
            if not sent and b'rows key:' in output:
                assert success or change_policy, 'Unexpected credential prompt'
                if change_policy:
                    entry['actor'] = 'changed'
                    save()
                os.write(fd, canary + b'\n')
                sent = True
    finally:
        os.close(fd)
    code = os.waitstatus_to_exitcode(os.waitpid(pid,0)[1])
    assert canary not in output, 'Prompt leaked input'
    assert code == (0 if success else 2) and sent == (success or change_policy), code
    assert not list(pathlib.Path('/run').glob('appweval-todo.*'))

invoke()  # missing policy
entry = dict(environment='dedicated-test',endpoint='https://todo-lab.invalid/v1',
             project='appweval-todo',database='todo',tenant='6b1d10420007fd2720f0',actor='test',
             runtimes=dict(client='app',database='db',worker='job',
             function='4702df37a82c41cc17307037c3957f0bc406bd3820c1a5eb0ca812978b6848e3'),
             operations=['read','fixture.create','fixture.delete'],expires='2099-01-01T00:00:00.000Z')
def save():
    policy.write_text(json.dumps(dict(version=1,targets={'appweval-todo':entry})))
save()
verify_host()
invoke()  # no host key
assert not envelope.exists()
# Only the ephemeral /var inside this namespace is used for this test key.
subprocess.run(['systemd-creds','setup'],check=True,stderr=subprocess.DEVNULL)
pin = pathlib.Path('/etc/appweval-todo.hosts')
pin.chmod(0o666)
invoke()  # valid policy but insecure host must never prompt
pin.chmod(0o644)
invoke(args=('forbidden',))
assert subprocess.run([program],stdin=subprocess.DEVNULL,capture_output=True).returncode == 2
entry['project']='other'
save()
invoke()  # wrong project even with encryption available
entry['project']='appweval-todo'
save()
invoke(change_policy=True)
assert not envelope.exists()
invoke(True)
assert envelope.stat().st_mode & 0o777 == 0o600
original = envelope.read_bytes()
assert canary not in original
invoke()  # existing envelope
assert envelope.read_bytes() == original

def decrypt(name, timestamp='now'):
    return subprocess.run(['systemd-creds','decrypt','--name='+name,'--timestamp='+timestamp,
                           str(envelope),'-'],capture_output=True)
result = decrypt('todo-rows')
header = b'todo-v1:' + hashlib.sha256(policy.read_bytes()).hexdigest().encode() + b'\n'
assert result.returncode == 0 and result.stdout == header + canary
assert decrypt('another-service').returncode != 0
assert decrypt('todo-rows','+16min').returncode != 0
# Switch only the disposable namespace to loopback for the TLS peer.
pin.write_text('127.0.0.1 todo-lab.invalid\n')
exercise(result.stdout, canary, policy)
print('PASS: static host checks, isolated Todo key prompt, policy binding, no overwrite, name, expiry, unit verification and Unix-only TLS consumer')
PY
SANDBOX
