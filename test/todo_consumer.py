"""One-shot offline reader. Requires a local synthetic peer and no IP sockets."""
import errno
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import socket
import ssl
import stat
import subprocess
import sys

POLICY = Path('/etc/appweval/targets.yaml')
CREDENTIAL = '/run/credentials/appweval-todo-test.service/todo-rows'
HOST = 'todo-test.invalid'
PEER = '/run/todo-test/peer.sock'


class LocalTLS(http.client.HTTPSConnection):
    def connect(self):
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as local:
            local.settimeout(self.timeout)
            local.connect(PEER)
            self.sock = self._context.wrap_socket(local, server_hostname=HOST)


def restricted():
    interfaces = Path('/proc/net/dev').read_text().splitlines()[2:]
    if [line.partition(':')[0].strip() for line in interfaces] != ['lo']:
        return False
    for family in (socket.AF_INET, socket.AF_INET6):
        try:
            with socket.socket(family, socket.SOCK_STREAM):
                return False
        except OSError as error:
            if error.errno not in (errno.EPERM, errno.EAFNOSUPPORT):
                return False
    return True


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
    return key


def check():
    if len(sys.argv) != 1 or not restricted():
        return False
    key = load_key()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.load_verify_locations('/run/todo-test/peer.crt')
    for table in ('tasks', 'completion_receipts'):
        conn = LocalTLS(HOST, context=context, timeout=2)
        try:
            conn.request('GET', f'/v1/tablesdb/todo/tables/{table}/rows/{TASK}', headers={
                'Host': HOST, 'X-Appwrite-Project': 'appweval-todo', 'X-Appwrite-Key': key})
            response = conn.getresponse()
            if response.status != 200 or response.headers.get_content_type() != 'application/json':
                return False
            data = response.read(4097)
            if len(data) > 4096 or response.getheader('Content-Length') != str(len(data)):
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
