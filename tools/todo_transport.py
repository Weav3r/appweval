"""Fixed Todo read transport. No entry point, credential loader or live authorization."""
import errno
import http.client
import json
from pathlib import Path
import re
import socket
import ssl
import stat
import subprocess

PEER = '/run/appweval-todo-egress/https.sock'


def destination():
    result = subprocess.run(['/usr/local/libexec/todo-destination'], env={}, check=True,
                            capture_output=True, timeout=3)
    target = json.loads(result.stdout)
    return target['host'], target['digest'].encode('ascii')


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


class _LocalTLS(http.client.HTTPSConnection):
    def connect(self):
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as local:
            local.settimeout(self.timeout)
            local.connect(PEER)
            self.sock = self._context.wrap_socket(local, server_hostname=self.host)


def read_row(table, row_id, key, binding):
    if (table not in ('tasks', 'completion_receipts') or
            not re.fullmatch('[0-9a-f]{32}', row_id) or
            not re.fullmatch(rb'[!-~]{32,2048}', key) or not restricted()):
        raise ValueError()
    host, digest = destination()
    if binding != b'todo-v1:' + digest:
        raise ValueError()
    ca = Path('/etc/appweval/todo-ca.pem')
    for path in (ca.parent, ca):
        info = path.lstat()
        expected = stat.S_ISDIR if path == ca.parent else stat.S_ISREG
        if not expected(info.st_mode) or info.st_uid != 0 or info.st_mode & 0o022:
            raise ValueError()
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.hostname_checks_common_name = False
    context.load_verify_locations(cafile=ca)
    conn = _LocalTLS(host, context=context, timeout=2)
    try:
        conn.request('GET', f'/v1/tablesdb/todo/tables/{table}/rows/{row_id}', headers={
            'X-Appwrite-Project': 'appweval-todo', 'X-Appwrite-Key': key})
        response = conn.getresponse()
        if (response.status != 200 or response.headers.get_content_type() != 'application/json'
                or response.getheader('Transfer-Encoding') is not None):
            raise ValueError()
        data = response.read(4097)
        if len(data) > 4096 or response.getheader('Content-Length') != str(len(data)):
            raise ValueError()
        row = json.loads(data)
        if row.get('$databaseId') != 'todo' or row.get('$tableId') != table or row.get('$id') != row_id:
            raise ValueError()
        return row
    finally:
        conn.close()
