"""Fake Appwrite peer for todo_key.sh's private network namespace."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import ssl
import subprocess
import threading


def exercise(payload, canary, policy):
    credential = Path('/run/credentials/todo-test.service/todo-rows')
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
                            self.headers.get('Host') == 'appw.appexpanse.space' and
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
            self.end_headers()
            self.wfile.write(body)

    def probe(case, count, *args):
        nonlocal fault
        fault = case
        requests.clear()
        result = subprocess.run(['/usr/bin/python3', '-I', '/consumer.py', *args],
                                env={}, capture_output=True, timeout=4)
        assert not result.stdout and not result.stderr, 'Unexpected consumer output'
        assert result.returncode == (0 if case == 'ok' else 2), case
        assert requests == [True] * count, case

    fault = None
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain('/tmp/test.crt', '/tmp/test.key')
    with HTTPServer(('127.0.0.1', 18443), Peer) as server:
        server.socket = context.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            probe('ok', 2)
            for case in ('redirect', 'denied', 'oversize', 'echo', 'ownerId', 'runId',
                         '$id', '$databaseId', '$tableId', '$permissions', 'done'):
                probe(case, 1)
            probe('taskId', 2)
            probe('arguments', 0, 'other')
            trust = Path('/tmp/test.crt')
            original_cert = trust.read_bytes()
            trust.write_bytes(Path('/tmp/unrelated.crt').read_bytes())
            probe('untrusted certificate', 0)
            trust.write_bytes(original_cert)
            probe('ok', 2)
            original = policy.read_bytes()
            changed = json.loads(original)
            changed['targets']['appweval-todo']['actor'] = 'different-operator'
            policy.write_text(json.dumps(changed))
            assert policy.read_bytes() != original
            probe('policy changed after sealing', 0)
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
