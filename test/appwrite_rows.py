"""Exercise the real Appwrite CLI against a disposable TablesDB HTTP fake."""
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import subprocess
import sys
import threading
from urllib.parse import parse_qs, urlsplit

# Never let `appwrite client` touch an operator profile, even on direct invocation.
if (__file__ != '/rows.py' or Path.cwd() != Path('/work') or not __debug__ or
        [line.split(':')[0].strip() for line in Path('/proc/net/dev').read_text().splitlines()[2:]] != ['lo']):
    sys.exit('Run through test/appwrite_cli.sh in its private namespace')

CLI = sys.argv[1:]
project = 'fixture-test'
key = 'dummy-offline-only'  # Literal fake marker, never a real key in argv.
base = '/v1/tablesdb/todo/tables/tasks/rows'
foreign = {'$id': 'other', 'runId': 'other-run', 'ownerId': 'owner'}
rows = {'other': foreign.copy()}
errors = []


class Tables(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, payload=None):
        body = b'' if payload is None else json.dumps(payload).encode()
        self.send_response(status)
        # Negative control: CLI 28.19 reports an error parsing a bodyless
        # delete response advertised as JSON, even after the delete committed.
        if payload is not None or self.command == 'DELETE' and run == 'ambiguous':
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
            assert row_id == run and row_id not in rows
            assert body['data'] == data and body['permissions'] == permissions
            rows[row_id] = {'$id': row_id, '$tableId': 'tasks', '$databaseId': 'todo',
                            '$permissions': permissions, **data}
            return self.reply(201, rows[row_id])
        if self.command == 'GET' and url.path == base:
            query = parse_qs(url.query)
            assert query == {f'queries[{i}]': [json.dumps(q)] for i, q in enumerate(filters)}
            matches = [r for r in rows.values() if r['runId'] == run and r['ownerId'] == 'owner']
            return self.reply(200, {'total': len(matches), 'rows': matches})
        assert url.path == f'{base}/{run}'
        if self.command == 'GET':
            return self.reply(200, rows[run])
        assert self.command == 'DELETE' and rows[run]['runId'] == run
        del rows[run]
        return self.reply(204)

    def dispatch(self):
        try:
            self.handle_request()
        except Exception as exc:
            errors.append((self.command, exc.__traceback__.tb_next.tb_lineno))
            self.reply(400, {'message': 'Unexpected fixture request'})

    do_POST = do_GET = do_DELETE = dispatch


def invoke(*args, expected_exit=0):
    result = subprocess.run([*CLI, *args], stdin=subprocess.DEVNULL, capture_output=True,
                            timeout=8, env={'HOME': '/tmp/rows-home', 'PATH': os.environ['PATH']},
                            cwd='/tmp/rows-work')
    assert not errors, errors
    assert result.returncode == expected_exit, (args[:2], result.returncode)
    assert key.encode() not in result.stdout + result.stderr
    return result.stdout


def table(action, *args, expected_exit=0):
    output = [] if action == 'delete-row' else ['--raw']
    return invoke('tablesdb', action, '--database-id', 'todo', '--table-id', 'tasks',
                  *args, *output, expected_exit=expected_exit)


Path('/tmp/rows-home').mkdir(mode=0o700)
Path('/tmp/rows-work').mkdir(mode=0o700)
with HTTPServer(('127.0.0.1', 0), Tables) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    invoke('client', '--endpoint', f'http://127.0.0.1:{server.server_port}/v1',
           '--project-id', project, '--key', key)
    for run in ('first', 'second', 'ambiguous'):
        data = {'runId': run, 'ownerId': 'owner', 'title': 'Fixture', 'done': False}
        permissions = ['read("user:owner")']
        filters = [{'method': 'equal', 'attribute': k, 'values': [data[k]]} for k in ('runId', 'ownerId')]
        queries = [arg for item in filters for arg in ('--queries', json.dumps(item))]
        created = json.loads(table('create-row', '--row-id', run, '--data', json.dumps(data),
                                   '--permissions', permissions[0]))
        stored = json.loads(table('get-row', '--row-id', run))
        assert created == stored == rows[run] and stored['done'] is False
        assert json.loads(table('list-rows', *queries)) == {'total': 1, 'rows': [stored]}
        table('delete-row', '--row-id', run, '--force', expected_exit=1 if run == 'ambiguous' else 0)
        assert json.loads(table('list-rows', *queries)) == {'total': 0, 'rows': []}
        assert rows == {'other': foreign}
    server.shutdown()
print('PASS: real Appwrite CLI, two offline fixture cycles, ambiguous delete reconciled, foreign row preserved')
