"""Real fixture commands and Appwrite CLI, disposable TablesDB HTTP fake."""
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import re
import subprocess
import sys
import threading
from urllib.parse import parse_qs, urlsplit

if (__file__ != '/rows.py' or Path.cwd() != Path('/work') or not __debug__ or
        [line.split(':')[0].strip() for line in Path('/proc/net/dev').read_text().splitlines()[2:]] != ['lo']):
    sys.exit('Run through test/appwrite_cli.sh in its private namespace')

project = 'fixture-test'
key = 'dummy-offline-only'  # Public marker, never a real key in argv.
base = '/v1/tablesdb/todo/tables/tasks/rows'
foreign = {'$id': 'other', 'runId': 'other-run', 'ownerId': 'owner'}
rows = {'other': foreign.copy()}
errors, created, deleted = [], [], []
fault = None


class Tables(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, payload=None):
        body = b'' if payload is None else json.dumps(payload).encode()
        self.send_response(status)
        if payload is not None or fault == 'ambiguous-delete':
            self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def handle_request(self):
        url = urlsplit(self.path)
        if self.command == 'GET' and url.path == '/v1/health/version':
            return self.reply(200, {'version': '1.8.0'})
        assert self.headers.get('X-Appwrite-Project') == project
        assert self.headers.get('X-Appwrite-Key') == key
        assert not self.headers.get('Cookie')
        if self.command == 'POST' and url.path == base:
            body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            row_id = body['rowId']
            assert re.fullmatch('[0-9a-f]{32}', row_id) and row_id not in rows
            assert body['data'] == {'runId': 'fx-' + row_id, 'ownerId': 'owner', 'title': 'Fixture', 'done': False}
            assert body['permissions'] == ['read("user:owner")']
            created.append(row_id)
            rows[row_id] = {'$id': row_id, '$tableId': 'tasks', '$databaseId': 'todo',
                            '$sequence': str(len(created)), '$permissions': body['permissions'], **body['data']}
            if fault == 'lost-create':
                return self.reply(503, {'message': 'unknown outcome'})
            return self.reply(201, rows[row_id])
        if self.command == 'GET' and url.path == base:
            query = parse_qs(url.query)
            filters = {}
            for i in range(len(query)):
                raw, = query[f'queries[{i}]']
                q = json.loads(raw)
                assert q['method'] == 'equal' and len(q['values']) == 1
                filters[q['attribute']] = q['values'][0]
            assert list(filters) in (['runId', 'ownerId'], ['$id'])
            matches = [r for r in rows.values() if all(r[k] == v for k, v in filters.items())]
            return self.reply(200, {'total': len(matches), 'rows': matches})
        row_id = url.path.split('/')[-1]
        assert url.path == f'{base}/{row_id}' and row_id in created
        if self.command == 'GET':
            return self.reply(200, rows[row_id])
        assert self.command == 'DELETE' and rows[row_id]['runId'] == 'fx-' + row_id
        deleted.append(row_id)
        if fault == 'failed-delete':
            return self.reply(403, {'message': 'refused'})
        del rows[row_id]
        return self.reply(204)

    def dispatch(self):
        try:
            self.handle_request()
        except Exception as exc:
            errors.append((self.command, exc.__traceback__.tb_next.tb_lineno))
            self.reply(400, {'message': 'Unexpected fixture request'})

    do_POST = do_GET = do_DELETE = dispatch


def invoke(args, expected=0):
    result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, timeout=20,
                            env={'HOME': '/tmp/rows-home', 'PATH': os.environ['PATH']}, cwd='/work' if args[0] == '/fixtures' else '/tmp/rows-work')
    assert not errors, errors
    assert result.returncode == expected, (args[:3], result.returncode, expected, len(created), len(deleted))
    assert key.encode() not in result.stdout + result.stderr
    return result.stdout


def fixture(command, handle=None, expected=0):
    args = command.split()
    if handle:
        args.extend(['--run', handle])
    output = invoke(['/fixtures', *args, '--json'], expected)
    assert b'ownerId' not in output and b'permissions' not in output
    report = json.loads(output)
    assert report['profile'] == 'offline-appwrite-cli' and not report['liveAllowed']
    return report


Path('/tmp/rows-home').mkdir(mode=0o700)
Path('/tmp/rows-work').mkdir(mode=0o700)
with HTTPServer(('127.0.0.1', 0), Tables) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    invoke([*sys.argv[1:], 'client', '--endpoint', f'http://127.0.0.1:{server.server_port}/v1',
            '--project-id', project, '--key', key])
    assert fixture('fixture plan')['owned'] == ['task'] and not created
    for mode in (None, None, 'ambiguous-delete', 'failed-delete'):
        handle = fixture('fixture prepare')['fixture']
        row_id = handle[3:]
        fixture('fixture prepare', handle)
        assert created.count(row_id) == 1
        assert fixture('fixture verify', handle)['phase'] == 'ready'
        assert fixture('cleanup --dry-run', handle)['remaining'] == 1 and row_id not in deleted
        fault = mode
        if mode == 'failed-delete':
            assert fixture('cleanup --apply', handle, 3)['cleanup'] == 'unresolved'
            assert row_id in rows and handle in fixture('fixture pending')['pending']
            fault = None
        cleaned = fixture('cleanup --apply', handle)
        assert cleaned['cleanup'] == 'verified'
        assert cleaned['deleteAcknowledged'] == (mode != 'ambiguous-delete')
        fault = None
        fixture('cleanup --apply', handle)
        fixture('fixture verify-clean', handle)
        assert deleted.count(row_id) == (2 if mode == 'failed-delete' else 1)
        assert rows == {'other': foreign}
    assert not fixture('fixture pending')['pending']
    handle = fixture('fixture prepare')['fixture']
    row = rows[handle[3:]]
    other = fixture('fixture prepare')['fixture']
    assert fixture('fixture pending')['pending'] == sorted([handle, other])
    rows['extra'] = {**row, '$id': 'extra'}
    fixture('cleanup --apply', handle, 3)
    assert handle[3:] not in deleted
    del rows['extra']
    for field, changed in [('ownerId', 'other'), ('$sequence', '999'), ('$permissions', [])]:
        original = row[field]
        row[field] = changed
        fixture('cleanup --apply', handle, 3)
        assert handle[3:] not in deleted
        row[field] = original
    fixture('cleanup --apply', handle)
    fixture('fixture verify', other)
    fixture('cleanup --apply', other)
    fault = 'lost-create'
    handle = fixture('fixture prepare', expected=2)['fixture']
    fault = None
    fixture('fixture prepare', handle, 2)
    fixture('cleanup --apply', handle, 3)
    assert created.count(handle[3:]) == 1 and handle[3:] not in deleted
    assert fixture('fixture pending')['pending'] == [handle] and rows['other'] == foreign
    server.shutdown()
print('PASS: fixture commands via Appwrite CLI, two cycles, retries, ownership and uncertain allocation')
