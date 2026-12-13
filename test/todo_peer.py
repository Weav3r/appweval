"""Fake Appwrite peer for todo_key.sh's private network namespace."""
from configparser import ConfigParser
from http.server import BaseHTTPRequestHandler
from socketserver import TCPServer
from contextlib import contextmanager
import time
import json
from pathlib import Path
import socket
import ssl
import subprocess
import threading


@contextmanager
def relay():
    unit = ConfigParser(interpolation=None)
    unit.read(['/tmp/units/appweval-todo-egress.socket', '/tmp/units/appweval-todo-egress.service'])
    destination = unit['Service']['ExecStart'].split()
    assert destination == ['/usr/bin/python3', '-I', '-B', '/usr/local/libexec/todo_relay.py']
    assert unit['Service']['IPAddressDeny'] == 'any' and 'IPAddressAllow' not in unit['Service']
    path = Path(unit['Socket']['ListenStream'])
    assert unit['Socket']['SocketMode'] == '0600'
    assert unit['Socket']['SocketUser'] == 'appweval-reader'
    assert unit['Service']['BindReadOnlyPaths'] == '/etc/appweval-todo.hosts /etc/appweval/targets.yaml'
    assert 'LoadCredentialEncrypted' not in unit['Service']
    command = ['/usr/bin/systemd-socket-activate', '--listen=' + str(path), '--', *destination]
    with subprocess.Popen(command, env={}, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL) as proc:
        try:
            for _ in range(100):
                if path.is_socket():
                    break
                time.sleep(0.01)
            assert path.is_socket()
            path.chmod(0o600)
            yield proc, path
        finally:
            proc.terminate()
            path.unlink(missing_ok=True)


def exercise(payload, canary, policy):
    unit = ConfigParser(interpolation=None)
    unit.read('/appweval-todo-test.service')
    service = unit['Service']
    assert service['PrivateNetwork'] == 'yes' and service['IPAddressDeny'] == 'any'
    assert service['RestrictAddressFamilies'] == 'AF_UNIX'
    assert service['LoadCredentialEncrypted'] == 'todo-rows:/run/todo-test/envelope.cred'
    reader = service['ExecStart'].split()
    assert reader == ['/usr/bin/python3', '-I', '-B', '/usr/local/libexec/todo-test-reader.py']
    credential = Path('/run/credentials/appweval-todo-test.service/todo-rows')
    credential.parent.mkdir(parents=True, mode=0o700)
    credential.write_bytes(payload)
    credential.chmod(0o400)
    requests = []
    task, run, owner = 'a' * 32, 'b' * 32, 'c' * 32

    class Peer(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            table = 'tasks' if not requests else 'completion_receipts'
            requests.append(self.path == f'/v1/tablesdb/todo/tables/{table}/rows/{task}' and
                            self.headers.get('Host') == 'todo-lab.invalid' and
                            self.headers.get('X-Appwrite-Project') == 'appweval-todo' and
                            self.headers.get('X-Appwrite-Key') == canary.decode() and
                            'Cookie' not in self.headers and 'Authorization' not in self.headers)
            row = {'$databaseId': 'todo', '$tableId': table, '$id': task,
                   '$permissions': [f'read("user:{owner}")'], 'runId': run, 'ownerId': owner}
            row.update({'done': True} if table == 'tasks' else {'taskId': task})
            if fault in row:
                row[fault] = 'wrong'
            body = json.dumps(row).encode()
            if fault == 'oversize':
                body += b' ' * 4096
            if fault == 'echo':
                body = canary
            self.send_response({'redirect': 307, 'denied': 401}.get(fault, 200))
            if fault == 'redirect':
                self.send_header('Location', 'https://127.0.0.1:18443/untrusted')
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body) + (fault == 'truncated')))
            self.end_headers()
            self.wfile.write(body)

    def probe(case, count, *args):
        nonlocal fault
        fault = case
        requests.clear()
        prefix = [] if case == 'unrestricted' else ['/tmp/socket-filter']
        result = subprocess.run([*prefix, *reader, *args],
                                env={}, capture_output=True, timeout=4)
        assert not result.stdout and not result.stderr, 'Unexpected consumer output'
        assert result.returncode == (0 if case == 'ok' else 2), (case, result.returncode, requests)
        assert requests == [True] * count, case

    fault = None
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain('/tmp/test.crt', '/tmp/test.key')
    pin = Path('/etc/appweval-todo.hosts')
    original_pin = pin.read_bytes()
    for invalid_pin in ('127.0.0.1 wrong.invalid', 'not-an-ip todo-lab.invalid',
                        '127.0.0.1 todo-lab.invalid extra.invalid'):
        pin.write_text(invalid_pin)
        with relay() as (process, path), socket.socket(socket.AF_UNIX) as client:
            client.connect(str(path))
            assert process.wait(timeout=3) == 2
    pin.write_bytes(original_pin)
    with TCPServer(('127.0.0.1', 443), Peer) as server, relay():
        server.socket = context.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            # Exercise the library directly under the same filter. Invalid paths
            # must fail locally, not merely return a bad response from the peer.
            invalid = '''
import sys
sys.path.insert(0, '/usr/local/libexec')
from todo_transport import read_row, destination
binding = b'todo-v1:' + destination()[1]
for table, row in [('other', 'a'*32), ('tasks', '../other'), ('tasks', ''),
                   ('tasks', 'a'*32+'?queries[]=other'), ('tasks/../other', 'a'*32)]:
    try:
        read_row(table, row, b'x'*64, binding)
    except ValueError:
        continue
    raise SystemExit(1)
'''
            subprocess.run(['/tmp/socket-filter', '/usr/bin/python3', '-I', '-B', '-c', invalid],
                           env={}, check=True, timeout=4, capture_output=True)
            assert not requests
            probe('unrestricted', 0)
            probe('ok', 2)
            for case in ('redirect', 'denied', 'oversize', 'truncated', 'echo', 'ownerId', 'runId',
                         '$id', '$databaseId', '$tableId', '$permissions', 'done'):
                probe(case, 1)
            probe('taskId', 2)
            probe('arguments', 0, 'other')
            trust = Path('/etc/appweval/todo-ca.pem')
            original_cert = trust.read_bytes()
            trust.write_bytes(Path('/tmp/unrelated.crt').read_bytes())
            probe('untrusted certificate', 0)
            trust.write_bytes(Path('/tmp/wrong.crt').read_bytes())
            context.load_cert_chain('/tmp/wrong.crt', '/tmp/wrong.key')
            probe('trusted certificate for wrong hostname', 0)
            context.load_cert_chain('/tmp/test.crt', '/tmp/test.key')
            trust.write_bytes(original_cert)
            trust.chmod(0o666)
            probe('writable trust file', 0)
            trust.chmod(0o644)
            probe('ok', 2)
            original = policy.read_bytes()
            changed = json.loads(original)
            changed['targets']['appweval-todo']['actor'] = 'different-operator'
            policy.write_text(json.dumps(changed))
            assert policy.read_bytes() != original
            probe('policy changed after sealing', 0)
            changed = json.loads(original)
            changed['targets']['appweval-todo']['endpoint'] = 'https://different.invalid/v1'
            policy.write_text(json.dumps(changed))
            probe('destination changed after sealing', 0)
            policy.write_bytes(original)
            credential.chmod(0o644)
            probe('public credential', 0)
            credential.chmod(0o600)
            credential.write_bytes(payload + b'\r\nX-Injected: bad')
            probe('invalid credential', 0)
            credential.unlink()
            credential.symlink_to('/tmp/test.crt')
            probe('linked credential', 0)
        finally:
            server.shutdown()
