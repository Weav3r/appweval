"""Offline contract only. The only possible peer is a loopback test server."""
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import ssl
import stat
import subprocess
import sys

POLICY = Path('/etc/appweval/targets.yaml')
CREDENTIAL = '/run/credentials/todo-test.service/todo-rows'
HOST = 'appw.appexpanse.space'
# Fixed synthetic allocation; never accept an actor, path or target from a caller.
TASK = 'a' * 32
RUN = 'b' * 32
OWNER = 'c' * 32


def load_key():
    subprocess.run(['/usr/local/libexec/appweval', 'fixture', 'preflight', '--todo', '--json'],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env={})
    with os.fdopen(os.open(CREDENTIAL, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as f:
        info = os.fstat(f.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or info.st_mode & 0o077:
            raise ValueError()
        binding, _, key = f.read(4097).partition(b'\n')
    digest = hashlib.sha256(POLICY.read_bytes()).hexdigest().encode()
    if binding != b'todo-v1:' + digest or not re.fullmatch(rb'[!-~]{32,2048}', key):
        raise ValueError()
    return key


def check():
    if len(sys.argv) != 1:
        return False
    interfaces = Path('/proc/net/dev').read_text().splitlines()[2:]
    if [line.partition(':')[0].strip() for line in interfaces] != ['lo']:
        return False
    key = load_key()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.load_verify_locations('/tmp/test.crt')
    for table in ('tasks', 'completion_receipts'):
        # Numeric loopback only. The ephemeral test certificate must match this IP.
        conn = http.client.HTTPSConnection('127.0.0.1', 18443, context=context, timeout=2)
        try:
            conn.request('GET', f'/v1/tablesdb/todo/tables/{table}/rows/{TASK}', headers={
                'Host': HOST, 'X-Appwrite-Project': 'appweval-todo', 'X-Appwrite-Key': key})
            response = conn.getresponse()
            if response.status != 200 or response.headers.get_content_type() != 'application/json':
                return False
            data = response.read(4097)
            if len(data) > 4096:
                return False
            row = json.loads(data)
            expected = {'$databaseId': 'todo', '$tableId': table, '$id': TASK,
                        'ownerId': OWNER, 'runId': RUN, '$permissions': [f'read("user:{OWNER}")']}
            if any(row.get(k) != v for k, v in expected.items()):
                return False
            if table == 'tasks' and row.get('done') is not True:
                return False
            if table == 'completion_receipts' and row.get('taskId') != TASK:
                return False
        finally:
            conn.close()
    return True


if __name__ == '__main__':
    try:
        ok = check()
    except Exception:
        ok = False  # Never forward exception text, headers or response bytes.
    sys.exit(0 if ok else 2)
