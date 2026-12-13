"""One-shot offline reader. Requires a local synthetic peer and no IP sockets."""
import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

sys.path.insert(0, '/usr/local/libexec')
from todo_transport import read_row, restricted

POLICY = Path('/etc/appweval/targets.yaml')
CREDENTIAL = '/run/credentials/appweval-todo-test.service/todo-rows'
# Fixed synthetic allocation; never accept an actor, path or target from a caller.
TASK = 'a' * 32
RUN = 'b' * 32
OWNER = 'c' * 32


def load_key():
    snapshot = POLICY.read_bytes()
    subprocess.run(['/usr/local/libexec/appweval', 'fixture', 'preflight', '--todo', '--json'],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env={})
    with os.fdopen(os.open(CREDENTIAL, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as f:
        info = os.fstat(f.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
            raise ValueError()
        binding, _, key = f.read(4097).partition(b'\n')
    if POLICY.read_bytes() != snapshot:
        raise ValueError()
    digest = hashlib.sha256(snapshot).hexdigest().encode()
    if binding != b'todo-v1:' + digest or not re.fullmatch(rb'[!-~]{32,2048}', key):
        raise ValueError()
    return key, binding


def check():
    if len(sys.argv) != 1 or not restricted():
        return False
    key, binding = load_key()
    for table in ('tasks', 'completion_receipts'):
        row = read_row(table, TASK, key, binding)
        expected = {'ownerId': OWNER, 'runId': RUN, '$permissions': [f'read("user:{OWNER}")']}
        if any(row.get(k) != v for k, v in expected.items()):
            return False
        if table == 'tasks' and row.get('done') is not True:
            return False
        if table == 'completion_receipts' and row.get('taskId') != TASK:
            return False
    return True


if __name__ == '__main__':
    try:
        ok = check()
    except Exception:
        ok = False  # Never forward exception text, headers or response bytes.
    sys.exit(0 if ok else 2)
