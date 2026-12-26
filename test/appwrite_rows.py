"""Real fixture commands and Appwrite CLI, disposable TablesDB HTTP fake."""
import json
import os
import pty
import select
import secrets
import ssl
import time
from http.client import HTTPConnection
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
import re
import runpy
import subprocess
import sys
import termios
import threading
from urllib.parse import parse_qs, urlsplit

if (__file__ != '/rows.py' or Path.cwd() != Path('/work') or not __debug__ or
        [line.split(':')[0].strip() for line in Path('/proc/net/dev').read_text().splitlines()[2:]] != ['lo']):
    sys.exit('Run through test/appwrite_cli.sh in its private namespace')

project = 'fixture-test'
second_project = 'fixture-second-test'
endpoint = 'http://127.0.0.1:32721/v1'
email = 'operator@example.invalid'
password = 'dummy-offline-only'
alternate_port = 32724
cli_env = {'HOME': '/tmp/rows-home', 'PATH': '/usr/bin', 'TERM': 'dumb',
           'NO_COLOR': '1', 'APPWRITE_NO_UPDATE_CHECK': '1'}
signed_in = set()
requests = []
tables = '/v1/tablesdb/todo/tables/'
base = tables + 'tasks/rows'
receipts = tables + 'completion_receipts/rows'
receipt_rows = []
foreign = {'$id': 'other', 'runId': 'other-run', 'ownerId': 'owner'}
rows = {'other': foreign.copy()}
errors, created, deleted = [], [], []
fault = None


team_path = '/v1/teams/borrowed-team'
resource_db = '/v1/tablesdb/lifecycle'
resource_paths = {
    '/v1/users': ('actor', 'users', 'userId'),
    team_path + '/memberships': ('membership', 'memberships', 'membershipId'),
    resource_db + '/tables/primary/rows': ('primary', 'rows', 'rowId'),
    resource_db + '/tables/dependent/rows': ('dependent', 'rows', 'rowId'),
}
resources = {kind: {} for kind, _, _ in resource_paths.values()}
resource_sessions = {}
# Synthetic tenant grants are separate from the shared worker team. The
# client gets a random session secret, never a CLI cookie or a user selector.
client_sessions = {}
tenant_memberships = {}
marker_path = resource_db + '/tables/markers/rows/'
markers = {
    'first': {'$id': 'first', '$permissions': ['read("team:north/member")']},
    'second': {'$id': 'second', '$permissions': ['read("team:south/member")']},
}


def client_read(secret, marker, expected):
    connection = HTTPConnection('127.0.0.1', 32721, timeout=5)
    try:
        connection.request('GET', marker_path + marker, headers={
            'X-Appwrite-Project': project, 'X-Appwrite-Session': secret})
        response = connection.getresponse()
        assert response.status == expected, (marker, response.status, expected)
        payload = json.loads(response.read())
        if expected == 200:
            assert payload == markers[marker]
        else:
            assert payload == {'code': expected}
    finally:
        connection.close()


def grant_client(record, team):
    uid, sid = record['actor'], record['sid']
    assert resource_sessions[uid] == [{'$id': sid, 'userId': uid}]
    assert uid not in tenant_memberships and resources['membership'][uid]['confirm']
    tenant_memberships[uid] = {'team': team, 'role': 'member', 'confirm': True}
    secret = secrets.token_hex(32)
    client_sessions[secret] = (uid, sid)
    return secret

changes = []
worker_path = '/v1/functions/fixture-worker/executions'
# CLI wire-format probe only. No client session is issued by this fake.
dummy_token = 'syntheticprobe01'
actor_model = runpy.run_path('/actor_rehearsal.py')
actor = actor_model['Peer']()
actor_path = '/v1/users/' + actor.uid
actor_sessions = [{'$id': sid, 'userId': 'session-probe'} for sid in ('unrelated', 'owned')]


def children(handle):
    return ['d' + str(i) + handle[3:] for i in range(3)]


def worker_commit(queued):
    # The single-threaded fake serializes the gate check and dependent write
    # with PATCH. Queued work carries no authority to bypass the current gate.
    handle = queued['primaryId']
    primary = resources['primary'].get(handle)
    if not primary or primary.get('workerOpen') is not True:
        return False
    assert queued['runId'] == handle and queued['$id'] in children(handle)
    resources['dependent'][queued['$id']] = queued.copy()
    return True


class Tables(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, payload=None):
        body = b'' if payload is None else json.dumps(payload).encode()
        self.send_response(status)
        if status == 201 and self.path == '/v1/account/sessions/email':
            self.send_header('Set-Cookie', f'a_session_console=dummy-test-session-{self.server.server_port}; Path=/; HttpOnly')
        if payload is not None or fault == 'ambiguous-delete':
            self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def inventory(self, url, key, records):
        query = parse_qs(url.query)
        args = [json.loads(query[f'queries[{i}]'][0]) for i in range(len(query))]
        if key != 'executions':
            q = args.pop(0)
            assert q['method'] == 'equal' and q['attribute'] in ('$id', 'userId', 'runId', 'primaryId')
            records = [r for r in records if r[q['attribute']] in q['values']]
        assert args.pop(0) == {'method': 'orderAsc', 'attribute': '$id'}
        assert args.pop(0) == {'method': 'limit', 'values': [2]}
        ordered = sorted(records, key=lambda r: r['$id'])
        total = len(ordered)
        if args:
            cursor, = args
            assert cursor['method'] == 'cursorAfter'
            after, = cursor['values']
            start = [r['$id'] for r in ordered].index(after) + 1
            if total == 3 and key == 'rows':
                if fault == 'short-page':
                    start = total
                if fault == 'stalled':
                    start -= 1
                    ordered = ordered[:start + 1]
                if fault == 'count-drift':
                    total -= 1
            ordered = ordered[start:]
        return self.reply(200, {'total': total, key: ordered[:2]})

    def resource_request(self, url):
        global fault
        if self.command == 'GET':
            if url.path == worker_path.removesuffix('/executions'):
                return self.reply(200, {'$id': 'fixture-worker', 'logging': fault != 'blind-worker',
                                        'deploymentId': 'other' if fault == 'worker-drift' else 'fixture-build'})
            if url.path == worker_path:
                jobs = [{'$id': f'job{i}', 'functionId': 'fixture-worker', 'deploymentId': 'fixture-build',
                         'status': 'completed'} for i in range(3)]
                if fault in ('waiting', 'processing', 'unknown'):
                    jobs[-1]['status'] = fault
                return self.inventory(url, 'executions', jobs)
            if url.path == team_path:
                return self.reply(200, {'$id': 'borrowed-team', 'name': 'Synthetic team',
                                        '$createdAt': '2025-01-01T00:00:00Z' if fault != 'replaced-team' else '2026-01-01T00:00:00Z'})
            if url.path == resource_db:
                return self.reply(200, {'$id': 'lifecycle', 'enabled': True})
            if url.path in (resource_db + '/tables/primary', resource_db + '/tables/dependent'):
                return self.reply(200, {'$id': url.path.split('/')[-1], 'databaseId': 'lifecycle',
                                        'enabled': True, 'rowSecurity': True, '$permissions': []})
        path = url.path.rsplit('/', 1)[0] if self.command in ('DELETE', 'PATCH') else url.path
        kind, key, param = resource_paths[path]
        records = resources[kind]
        if self.command == 'GET':
            return self.inventory(url, key, records.values())
        if self.command == 'PATCH':
            handle = url.path.split('/')[-1]
            assert kind == 'primary' and records[handle]['workerOpen'] is True
            body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            assert body == {'data': {'workerOpen': False}}
            if fault == 'refuse-fence':
                return self.reply(403, {'message': 'refused'})
            if fault == 'write-before-close':
                child = resources['dependent'][children(handle)[0]]
                assert worker_commit({**child, '$sequence': '999999'})
            records[handle]['workerOpen'] = False
            changes.append(('fence', kind, handle))
            if fault == 'lost-fence':
                return self.reply(503, {'message': 'lost acknowledgement'})
            return self.reply(200, records[handle])
        if self.command == 'DELETE':
            record_id = url.path.split('/')[-1]
            handle = records[record_id]['runId'] if kind == 'dependent' else record_id
            primary = resources['primary'].get(handle)
            assert primary is None or primary['workerOpen'] is False
            pending = [i for i in children(handle) if i in resources['dependent']]
            if pending:
                assert kind == 'dependent' and record_id == pending[-1]
            else:
                assert kind == next(k for k in reversed(resources) if handle in resources[k])
            if fault == 'refuse-primary' and kind == 'primary':
                return self.reply(403, {'message': 'refused'})
            assert not resource_sessions.get(handle)
            if kind == 'membership':
                tenant_memberships.pop(handle, None)
            retired = records.pop(record_id)
            if kind == 'dependent':
                assert not worker_commit(retired)
            if fault == 'worker-starts' or (fault == 'worker-at-end' and kind == 'actor'):
                fault = 'processing'
            changes.append(('delete', kind, handle))
            return self.reply(204)
        assert self.command == 'POST'
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        record_id = body[param]
        handle = body['data']['runId'] if kind == 'dependent' else record_id
        assert re.fullmatch('fx-[a-f0-9]{32}', handle)
        assert kind == next(k for k in resources if handle not in resources[k])
        if kind == 'dependent':
            assert record_id == next(i for i in children(handle) if i not in records)
        row = {'$id': record_id, '$createdAt': '2026-01-01T12:00:00Z'}
        if kind == 'actor':
            assert body == {'userId': handle, 'name': handle}
            row.update(name=handle, status=True, labels=[])
        elif kind == 'membership':
            assert body == {'membershipId': handle, 'userId': handle, 'roles': ['member']}
            row.update(teamId='borrowed-team', userId=handle, roles=['member'], confirm=True)
        else:
            data = dict(runId=handle, actorId=handle, teamId='borrowed-team')
            if kind == 'dependent':
                data['primaryId'] = handle
            else:
                data['workerOpen'] = True
            assert body == dict(rowId=record_id, data=data, permissions=[f'read("user:{handle}")'])
            row.update(data)
            row.update({'$databaseId': 'lifecycle', '$tableId': kind, '$sequence': str(len(changes)+1),
                        '$permissions': body['permissions']})
        records[record_id] = row
        changes.append(('create', kind, handle))
        return self.reply(201, row)

    def receipt_read(self, url):
        assert self.command == 'GET'
        base = '/v1/tablesdb/synthetic'
        if url.path == base:
            return self.reply(200, {'$id': 'synthetic', 'enabled': True})
        table = url.path.split('/')[5]
        assert table in receipt_rows_by_table
        if url.path == f'{base}/tables/{table}':
            return self.reply(200, {'$id': table, 'databaseId': 'synthetic', 'enabled': True,
                                    'rowSecurity': True, '$permissions': []})
        assert url.path == f'{base}/tables/{table}/rows'
        query = parse_qs(url.query)
        args = [json.loads(query[f'queries[{i}]'][0]) for i in range(len(query))]
        scope, select_fields, order, limit, *cursor = args
        run_field = 'batch' if table == 'items' else 'trace'
        assert scope['method'] == 'equal' and scope['attribute'] in (run_field, '$id')
        assert select_fields['method'] == 'select' and set(select_fields['values']) == {
            '$id', '$tableId', '$databaseId', '$updatedAt', '$permissions', '$sequence', run_field, 'author', 'space'}
        assert order == {'method': 'orderAsc', 'attribute': '$id'}
        assert limit == {'method': 'limit', 'values': [16]}
        matches = [r for r in receipt_rows_by_table[table] if r[scope['attribute']] in scope['values']]
        total = len(matches)
        if fault == 'receipt-replaced' and scope['attribute'] == '$id' and matches:
            matches[0] = {**matches[0], '$sequence': '9999'}
        if cursor:
            after, = cursor
            assert after['method'] == 'cursorAfter'
            matches = [r for r in matches if r['$id'] > after['values'][0]]
        return self.reply(200, {'total': total, 'rows': matches[:16]})

    def handle_request(self):
        global fault, last_deleted
        port = self.server.server_port
        url = urlsplit(self.path)
        requests.append((self.command, url.path))
        assert not self.headers.get('X-Appwrite-Key')
        if url.path.startswith(marker_path):
            assert self.command == 'GET' and not url.query
            assert self.headers['X-Appwrite-Project'] == project
            assert not any(self.headers.get(h) for h in ('Cookie', 'X-Appwrite-Mode', 'X-Appwrite-JWT'))
            uid, sid = client_sessions.get(self.headers.get('X-Appwrite-Session'), (None, None))
            if (not resources['actor'].get(uid, {}).get('status') or
                    {'$id': sid, 'userId': uid} not in resource_sessions.get(uid, [])):
                return self.reply(401, {'code': 401})
            row = markers[url.path.removeprefix(marker_path)]
            member = tenant_memberships.get(uid)
            if member and member['confirm'] is True:
                grant = 'read("team:{team}/{role}")'.format(**member)
                if grant in row['$permissions']:
                    return self.reply(200, row)
            return self.reply(403, {'code': 403})
        if self.command == 'GET' and url.path == '/v1/health/version':
            return self.reply(200, {'version': '1.8.0'})
        if self.command == 'POST' and url.path == '/v1/account/sessions/email':
            assert port not in signed_in and self.headers['X-Appwrite-Project'] == 'console'
            body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            assert body['email'] == email and body['password'] == password
            signed_in.add(port)
            return self.reply(201, {'$id': 'test-session', 'userId': 'fixture-operator'})
        session = SimpleCookie(self.headers.get('Cookie', '')).get('a_session_console')
        assert port in signed_in and session and session.value == f'dummy-test-session-{port}'
        if self.command == 'DELETE' and url.path == '/v1/account/sessions/current':
            signed_in.remove(port)
            return self.reply(204)
        if self.command == 'GET' and url.path == '/v1/account':
            assert self.headers['X-Appwrite-Project'] == 'console'
            if fault == 'expired':
                return self.reply(401, {'message': 'Session expired', 'code': 401, 'type': 'user_unauthorized'})
            operator_id = 'wrong' if fault == 'actor' else 'fixture-operator'
            return self.reply(200, {'$id': operator_id, 'status': fault != 'inactive', 'email': email, 'name': 'Test operator'})
        selected_project = self.headers.get('X-Appwrite-Project')
        if port == alternate_port:
            assert selected_project == 'alternate'
        else:
            assert selected_project in (project, second_project)
        assert self.headers.get('X-Appwrite-Mode') == 'admin'
        assert not self.headers.get('X-Appwrite-Environment')
        if self.command == 'GET' and url.path == '/v1/project':
            expected_team = {project: 'fixture-org', second_project: 'fixture-second-org',
                             'alternate': 'alternate-org'}[selected_project]
            return self.reply(200, {'$id': 'wrong' if fault == 'project' else selected_project,
                                    'teamId': 'wrong' if fault == 'team' else expected_team})
        if selected_project == 'alternate':
            return self.receipt_read(url)
        assert selected_project == project
        match = re.fullmatch(r'/v1/users/(fx-[a-f0-9]{32})/sessions(?:/([a-f0-9]{24}))?', url.path)
        if match:
            handle, sid = match.groups()
            assert handle in resources['actor']
            sessions = resource_sessions.get(handle, [])
            if self.command == 'GET':
                assert sid is None
                return self.reply(200, {'total': len(sessions), 'sessions': sessions})
            assert self.command == 'DELETE' and sessions == [{'$id': sid, 'userId': handle}]
            assert resources['primary'][handle]['workerOpen'] and handle in resources['membership']
            assert all(row in resources['dependent'] for row in children(handle))
            if fault == 'deny-revoke':
                return self.reply(403, {'message': 'refused'})
            del resource_sessions[handle]
            for secret, binding in list(client_sessions.items()):
                if binding == (handle, sid):
                    del client_sessions[secret]
            return self.reply(204)
        if url.path == '/v1/users' and actor.uid in parse_qs(url.query).get('queries[0]', [''])[0]:
            assert self.command == 'GET'
            return self.inventory(url, 'users', actor.users)
        if url.path == actor_path + '/sessions':
            assert self.command == 'GET'
            return self.reply(200, actor.inventory('sessions'))
        if url.path.startswith(actor_path + '/sessions/'):
            assert self.command == 'DELETE'
            actor.revoke(url.path.split('/')[-1])
            return self.reply(204)
        if url.path == actor_path:
            assert self.command == 'DELETE'
            actor.retire()
            return self.reply(204)
        if url.path == '/v1/users/session-probe/tokens':
            assert self.command == 'POST'
            body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            assert body == {'expire': 60, 'length': len(dummy_token)}
            return self.reply(201, {'$id': 'probe-token', 'userId': 'session-probe', 'secret': dummy_token})
        if url.path == '/v1/users/session-probe/sessions':
            assert self.command == 'GET'
            return self.reply(200, {'total': len(actor_sessions), 'sessions': actor_sessions})
        if url.path == '/v1/users/session-probe/sessions/owned':
            assert self.command == 'DELETE' and actor_sessions[-1]['$id'] == 'owned'
            actor_sessions.pop()
            return self.reply(204)
        if url.path.startswith(('/v1/users', team_path, resource_db, '/v1/functions/fixture-worker')):
            return self.resource_request(url)
        if self.command == 'POST' and url.path.startswith('/v1/databases/'):
            wire.append((url.path, json.loads(self.rfile.read(int(self.headers['Content-Length'])))))
            return self.reply(201, {'key': 'test'})
        if self.command == 'GET' and url.path == '/v1/functions/todo-completion':
            return self.reply(200, {'$id': 'todo-completion', 'enabled': True, 'runtime': 'dart-3.5',
                                    'deploymentId': 'other' if fault == 'worker' else '6b1eab29d591c2a43238',
                                    'events': ['databases.todo.collections.tasks.documents.*.update'],
                                    'execute': ['any'] if fault == 'public' else [],
                                    'scopes': ['rows.read', 'rows.write']})
        if self.command == 'GET' and url.path == '/v1/tablesdb/todo':
            if fault == 'after-first-inventory':
                row_id = deleted[-1]
                receipt_rows.append({'$id': 'late', 'runId': 'other', 'ownerId': 'other', 'taskId': row_id})
                fault = None
            return self.reply(200, {'$id': 'todo', 'enabled': fault != 'disabled-db'})
        if self.command == 'GET' and url.path in (tables + 'tasks', tables + 'completion_receipts'):
            table = url.path.split('/')[-1]
            grants = ['create("users")'] if table == 'tasks' else []
            if fault == 'grants':
                grants.append('read("any")')
            if fault == 'receipt-grant' and table == 'completion_receipts':
                grants.append('create("users")')
            return self.reply(200, {'$id': table, 'databaseId': 'wrong' if fault == 'database' else 'todo',
                                    'enabled': fault != 'disabled',
                                    'rowSecurity': not (fault == 'insecure' and table == 'completion_receipts'),
                                    '$permissions': grants})
        if self.command == 'POST' and url.path == base:
            body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            row_id = body['rowId']
            assert re.fullmatch('[0-9a-f]{32}', row_id) and row_id not in rows
            owner = body['data']['ownerId']
            assert re.fullmatch('fx-[0-9a-f]{32}', owner) and owner != 'fx-' + row_id
            assert body['data'] == {'runId': 'fx-' + row_id, 'ownerId': owner, 'title': 'Fixture', 'done': False}
            assert body['permissions'] == [f'{op}("user:{owner}")' for op in ('read', 'update', 'delete')]
            created.append(row_id)
            rows[row_id] = {'$id': row_id, '$tableId': 'tasks', '$databaseId': 'todo',
                            '$createdAt': '2026-01-01T12:00:00.000+00:00', '$updatedAt': '2026-01-01T12:00:00.000+00:00',
                            '$sequence': str(len(created)), '$permissions': body['permissions'], **body['data']}
            if fault == 'lost-create':
                return self.reply(503, {'message': 'unknown outcome'})
            return self.reply(201, rows[row_id])
        if self.command == 'GET' and url.path in (base, receipts):
            query = parse_qs(url.query)
            filters = {}
            for i in range(len(query)):
                raw, = query[f'queries[{i}]']
                q = json.loads(raw)
                assert q['method'] == 'equal' and len(q['values']) == 1
                filters[q['attribute']] = q['values'][0]
            assert list(filters) in (['runId', 'ownerId'], ['$id']) or (url.path == receipts and list(filters) == ['taskId'])
            source = rows.values() if url.path == base else receipt_rows
            matches = [r for r in source if all(r[k] == v for k, v in filters.items())]
            return self.reply(200, {'total': len(matches), 'rows': matches})
        row_id = url.path.split('/')[-1]
        assert url.path == f'{base}/{row_id}' and row_id in created
        if self.command == 'GET':
            if fault == 'verification-read':
                fault = None
                return self.reply(403, {'message': 'unavailable'})
            return self.reply(200, rows[row_id])
        assert self.command == 'DELETE' and rows[row_id]['runId'] == 'fx-' + row_id
        last_deleted = rows[row_id].copy()
        deleted.append(row_id)
        if fault == 'failed-delete':
            return self.reply(403, {'message': 'refused'})
        del rows[row_id]
        if fault == 'late-receipt':
            fault = 'after-first-inventory'
        return self.reply(204)

    def dispatch(self):
        try:
            self.handle_request()
        except Exception as exc:
            trace = exc.__traceback__
            while trace.tb_next:
                trace = trace.tb_next
            errors.append((self.command, trace.tb_lineno))
            self.reply(400, {'message': 'Unexpected fixture request'})

    do_POST = do_GET = do_DELETE = do_PATCH = dispatch


def terminal(args, env, prompts, expected=0):
    # Exercise the CLI's real terminal prompt. No key or password in argv.
    master, slave = pty.openpty()
    termios.tcsetwinsize(slave, (24, 100))
    try:
        with subprocess.Popen(args, stdin=slave, stdout=slave, stderr=slave, env=env,
                              cwd='/tmp/rows-work') as proc:
            output = b''
            try:
                deadline = time.monotonic() + 10
                for prompt, reply in prompts:
                    while prompt not in output:
                        assert time.monotonic() < deadline and proc.poll() is None, ('Prompt unavailable', args[0], len(requests), errors)
                        if select.select([master], [], [], 0.1)[0]:
                            output += os.read(master, 4096)
                    os.write(master, reply.encode() + b'\r')
                status = proc.wait(timeout=8)
                while select.select([master], [], [], 0)[0]:
                    output += os.read(master, 4096)
                assert password.encode() not in output and b'dummy-test-session' not in output
                assert status == expected and not errors, (status, len(requests), errors)
                return output
            finally:
                if proc.poll() is None:
                    proc.kill()
    finally:
        os.close(master)
        os.close(slave)


login_prompts = [(b'Enter your email', email), (b'Enter your password', password)]


def invoke(args, expected=0, env=None):
    # Multi-resource cycles launch hundreds of separately bounded CLI reads.
    deadline = 60 if args[:2] == ['/fixtures', 'multi'] else 20
    result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True, timeout=deadline,
                            env=cli_env if env is None else env,
                            cwd='/work' if args[0] == '/fixtures' else '/tmp/rows-work')
    assert not errors, errors
    assert result.returncode == expected, (args[:3], result.returncode, expected, len(created), len(deleted))
    # `logout` prints the account email. Keep all CLI output private and only
    # expose the sanitized fixture command report to the surrounding tests.
    assert all(value.encode() not in result.stdout + result.stderr
               for value in (password, 'dummy-test-session', dummy_token))
    if args[0] == '/fixtures':
        assert email.encode() not in result.stdout + result.stderr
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


def crash_recovery(inventory, revoke, retire):
    checkpoint = Path('/work/retirement.json')
    uid = actor.uid

    def worker(stop, initial=None):
        # Only the initial process receives the confirmed ownership record.
        # Restarts get the expected actor ID, never the client or its credentials.
        with subprocess.Popen([sys.executable, '-IB', '/actor_worker.py'], env={}, cwd='/work',
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, text=True) as child:
            response = [uid, initial]
            try:
                for _ in range(16):
                    child.stdin.write(json.dumps(response) + '\n')
                    child.stdin.flush()
                    assert select.select([child.stdout], [], [], 5)[0], 'worker stalled'
                    action, value = json.loads(child.stdout.readline())
                    response = None
                    if action == 'inventory':
                        assert value in ('users', 'sessions')
                        response = inventory(value)
                    elif action == 'revoke':
                        assert actor.sessions == [{'$id': value, 'userId': uid}]
                        revoke(value)
                    elif action == 'retire':
                        assert not actor.sessions and len(actor.users) == 1
                        retire()
                    elif action == 'done':
                        assert stop is None
                        child.stdin.write('null\n')
                        child.stdin.flush()
                        assert child.wait(timeout=5) == 0
                        return
                    else:
                        assert action == 'saved' and value in ('revoking', 'deleting', 'clean')
                    # Kill before acknowledging either a checkpoint or a remote mutation.
                    if (value if action == 'saved' else action) == stop:
                        child.kill()
                        assert child.wait(timeout=5) == -9
                        return
                raise AssertionError('worker exceeded retirement request budget')
            finally:
                if child.poll() is None:
                    child.kill()

    def handoff(record):
        assert set(record) == {'uid', 'sid', 'digest', 'phase'}
        worker('revoking', record)
        raise actor_model['Interrupted']

    start = len(requests)
    try:
        actor_model['rehearse'](actor, inventory, revoke, retire, save=handoff)
    except actor_model['Interrupted']:
        pass
    else:
        raise AssertionError('missed worker handoff')
    assert checkpoint.stat().st_mode & 0o777 == 0o600
    for stop, phase in [('revoke', 'revoking'), ('deleting', 'deleting'),
                        ('retire', 'deleting'), ('clean', 'clean')]:
        worker(stop)
        assert json.loads(checkpoint.read_bytes())['phase'] == phase
    replay = len(requests)
    worker(None)
    assert requests[replay:] == [('GET', '/v1/users')]
    deletes = [path for method, path in requests[start:] if method == 'DELETE']
    assert deletes == [actor_path + '/sessions/' + json.loads(checkpoint.read_bytes())['sid'], actor_path]
    assert not actor.users and not actor.sessions and actor.verifier is None
    print('PASS: five SIGKILL restarts, one delete per resource and read-only clean replay')


def test_session_commands(config):
    global actor, actor_path
    # Match the fixture harness: never inherit project or endpoint selectors.
    clean = {k: cli_env[k] for k in ('HOME', 'PATH', 'NO_COLOR', 'APPWRITE_NO_UPDATE_CHECK')}

    def admin(action, *options):
        return invoke([*sys.argv[1:], 'users', action, *options, '--config-file', str(config),
                       '--raw'], env=clean)

    def users(action, *options):
        return admin(action, '--user-id', 'session-probe', *options)

    token = json.loads(users('create-token', '--expire', '60', '--length', str(len(dummy_token))))
    assert token['userId'] == 'session-probe' and token['$id'] == 'probe-token'
    assert token.get('secret') != dummy_token
    print('PASS: CLI raw output does not return the dummy login secret')
    for expected in (['unrelated', 'owned'], ['unrelated']):
        page = json.loads(users('list-sessions', '--total=true'))
        assert page['total'] == len(expected) and [s['$id'] for s in page['sessions']] == expected
        assert all(s['userId'] == 'session-probe' for s in page['sessions'])
        if 'owned' in expected:
            users('delete-session', '--session-id', 'owned', '--force')
    print('PASS: scoped session deletion preserves unrelated session on loopback')

    def inventory(kind):
        if kind == 'sessions':
            return json.loads(admin('list-sessions', '--user-id', actor.uid, '--total=true'))
        queries = [{'method': 'equal', 'attribute': '$id', 'values': [actor.uid]},
                   {'method': 'orderAsc', 'attribute': '$id'}, {'method': 'limit', 'values': [2]}]
        options = [arg for q in queries for arg in ('--queries', json.dumps(q))]
        return json.loads(admin('list', *options))

    def revoke(sid):
        admin('delete-session', '--user-id', actor.uid, '--session-id', sid, '--force')

    def retire():
        admin('delete', '--user-id', actor.uid, '--force')

    assert actor_model['rehearse'](actor, inventory, revoke, retire)
    assert not actor.users and not actor.sessions and actor.verifier is None
    print('PASS: CLI independently verified and retired the simulated client account and session')
    for stage in ('revoking', 'revoked', 'deleting', 'deleted'):
        actor = actor_model['Peer']()
        actor_path = '/v1/users/' + actor.uid
        start = len(requests)
        actor_model['interrupted_cycle'](actor, inventory, revoke, retire, stage)
        deletes = [path for method, path in requests[start:] if method == 'DELETE']
        assert len(deletes) == 2 and deletes[0].startswith(actor_path + '/sessions/')
        assert deletes[1] == actor_path
    print('PASS: CLI retirement recovery issued exactly one delete per session and account')
    actor = actor_model['Peer']()
    actor_path = '/v1/users/' + actor.uid
    crash_recovery(inventory, revoke, retire)


def test_resources():
    global fault
    def multi(command, handle=None, expected=0):
        return fixture('multi ' + command, handle, expected)

    def interrupt(command, stop, handle=None):
        args = ['/fixtures', 'multi', *command.split()]
        if handle:
            args.extend(['--run', handle])
        invoke(args, 77, dict(cli_env, FIXTURE_TEST_STOP=stop))

    order = [*resources, 'dependent', 'dependent']
    assert multi('fixture plan')['borrowed'] == ['team', 'worker']
    for fault in ('replaced-team', 'expired', 'project', 'blind-worker', 'worker-drift', 'processing'):
        multi('fixture preflight', expected=2)
        multi('fixture cycle', expected=2)
        assert not changes and not multi('fixture pending')['pending']
    fault = None
    for fault in ('lost-fence', None):
        result = multi('fixture cycle')
        assert changes.count(('fence', 'primary', result['fixture'])) == 1
        assert result['verification'] == 'passed' and result['cleanup'] == 'verified'
        assert result['cleanupPreview'] == order[::-1] and result['remaining'] == 0
        assert not any(resources.values())
        multi('fixture verify-clean', result['fixture'])
    # Simulate a client login after preparation. Only its independent receipt
    # authorizes revocation; a missing handoff cannot be reconstructed by list.
    handle = multi('fixture prepare')['fixture']
    sid = secrets.token_hex(12)
    resource_sessions[handle] = [{'$id': sid, 'userId': handle}]
    receipt = Path('/work') / (handle + '.session')
    record = {'actor': handle, 'created': resources['actor'][handle]['$createdAt'], 'sid': sid}
    before = len(requests)
    for drift in (None, {'actor': 'other'}, {'created': 'replaced'}, {'sid': 'wrong'}):
        if drift is not None:
            receipt.write_text(json.dumps({**record, **drift}))
        multi('cleanup --apply', handle, 3)
    receipt.write_text(json.dumps(record))  # external handoff from the simulated client
    resource_sessions[handle].append({'$id': secrets.token_hex(12), 'userId': handle})
    multi('cleanup --apply', handle, 3)
    resource_sessions[handle].pop()
    preview = multi('cleanup --dry-run', handle)
    assert preview['wouldCloseWorkerGate'] is True and preview['wouldRevokeSession'] is True
    assert sid not in json.dumps(preview)
    assert all(method == 'GET' for method, _ in requests[before:])
    fault = 'deny-revoke'
    multi('cleanup --apply', handle, 3)
    assert resources['primary'][handle]['workerOpen'] and resource_sessions[handle]
    fault = None
    before = len(requests)
    interrupt('cleanup --apply', 'revoked', handle)
    assert handle not in resource_sessions and resources['primary'][handle]['workerOpen']
    preview = multi('cleanup --dry-run', handle)
    assert preview['phase'] == 'fencing' and preview['wouldRevokeSession'] is False
    interrupt('cleanup --apply', 'fenced', handle)
    resource_sessions[handle] = [{'$id': sid, 'userId': handle}]
    late = len(requests)
    multi('cleanup --apply', handle, 3)
    assert all(method == 'GET' for method, _ in requests[late:])
    del resource_sessions[handle]  # independent reconciliation of the injected late session
    multi('cleanup --apply', handle)
    multi('fixture verify-clean', handle)
    deletes = [path for method, path in requests[before:] if method == 'DELETE']
    assert deletes[0] == f'/v1/users/{handle}/sessions/{sid}' and deletes[-1] == f'/v1/users/{handle}'
    assert len(deletes) == len(order) + 1 and not any(resources.values()) and not resource_sessions
    print('PASS: interrupted session handoff, late session refusal and account-last cleanup')
    # A job that won the race before the close must be detected by readback.
    raced = multi('fixture prepare')['fixture']
    first = children(raced)[0]
    original = resources['dependent'][first].copy()
    fault = 'write-before-close'
    before = len(requests)
    assert multi('cleanup --apply', raced, 3)['cleanup'] == 'unresolved'
    assert not any(method == 'DELETE' for method, _ in requests[before:])
    assert not resources['primary'][raced]['workerOpen']
    resources['dependent'][first] = original  # external reconciliation in fake
    fault = None
    multi('cleanup --apply', raced)
    assert changes.count(('fence', 'primary', raced)) == 1 and not any(resources.values())
    def handoff(run):
        sid = secrets.token_hex(12)
        resource_sessions[run] = [{'$id': sid, 'userId': run}]
        record = {'actor': run, 'created': resources['actor'][run]['$createdAt'], 'sid': sid}
        path = Path('/work') / (run + '.session')
        path.write_text(json.dumps(record))
        return path, record

    neighbor = multi('fixture prepare')['fixture']
    other_path, other = handoff(neighbor)
    snapshot = json.dumps(resources, sort_keys=True)
    interrupt('fixture prepare', 'partial')
    handle, = set(multi('fixture pending')['pending']) - {neighbor}
    assert multi('cleanup --dry-run', handle)['cleanupOrder'] == ['membership', 'actor']
    multi('fixture prepare', handle)
    own_path, own = handoff(handle)
    multi('fixture verify', handle)
    concurrent = before = len(requests)
    north = grant_client(own, 'north')
    south = grant_client(other, 'south')
    client_read(own['sid'], 'first', 401)  # a receipt ID is not a credential
    client_read(north, 'first', 200)
    client_read(north, 'second', 403)
    client_read(south, 'second', 200)
    client_read(south, 'first', 403)
    tenant_memberships[handle]['confirm'] = False
    client_read(north, 'first', 403)
    tenant_memberships[handle]['confirm'] = True
    client_read(north, 'first', 200)
    # Both accounts have the same creation timestamp. Neither a copied receipt
    # nor splicing one field from a concurrent run may authorize revocation.
    assert own['created'] == other['created'] and own['sid'] != other['sid']
    for path, local, foreign in ((own_path, own, other), (other_path, other, own)):
        for invalid in (foreign, {**local, 'actor': foreign['actor']}, {**local, 'sid': foreign['sid']}):
            path.write_text(json.dumps(invalid))
            multi('cleanup --dry-run', local['actor'], 2)
            multi('cleanup --apply', local['actor'], 3)
            assert multi('cleanup --dry-run', foreign['actor'])['wouldRevokeSession'] is True
        path.write_text(json.dumps(local))
    for fault in ('replaced-team', 'short-page', 'stalled', 'count-drift', 'waiting', 'processing', 'unknown'):
        multi('cleanup --dry-run', handle, 2)
        multi('cleanup --apply', handle, 3)
    fault = None
    last_child = children(handle)[-1]
    for kind, field, value in [('actor', 'status', False), ('membership', 'confirm', False),
                               ('membership', 'roles', ['owner']), ('primary', '$sequence', '99999'),
                               ('dependent', 'primaryId', neighbor), ('primary', '$permissions', [])]:
        item = resources[kind][last_child if kind == 'dependent' else handle]
        old = item[field]
        item[field] = value
        multi('fixture verify', handle, 2)
        multi('cleanup --dry-run', handle, 2)
        multi('cleanup --apply', handle, 3)
        item[field] = old
    assert all(method == 'GET' for method, _ in requests[before:])
    dependent = resources['dependent'].pop(last_child)
    assert worker_commit(dependent)  # positive control while open
    before = len(requests)
    preview = multi('cleanup --dry-run', handle)
    assert preview['remaining'] == len(order) and preview['wouldCloseWorkerGate'] is True
    assert all(method == 'GET' for method, _ in requests[before:])
    interrupt('cleanup --apply', 'revoked', handle)
    assert resource_sessions == {neighbor: [{'$id': other['sid'], 'userId': neighbor}]}
    client_read(north, 'first', 401)
    client_read(south, 'second', 200)
    client_read(south, 'first', 403)
    multi('fixture verify', neighbor)
    assert multi('cleanup --dry-run', neighbor)['wouldRevokeSession'] is True
    before = len(requests)
    fault = 'refuse-fence'
    assert multi('cleanup --apply', handle, 3)['cleanup'] == 'unresolved'
    assert resources['primary'][handle]['workerOpen'] and not any(
        method == 'DELETE' for method, _ in requests[before:])
    fault = None
    interrupt('cleanup --apply', 'fenced', handle)
    preview = multi('cleanup --dry-run', handle)
    assert preview['phase'] == 'fencing' and preview['wouldCloseWorkerGate'] is False
    multi('fixture prepare', handle, 2)
    assert not worker_commit(dependent)
    assert worker_commit(resources['dependent'][children(neighbor)[0]])
    interrupt('cleanup --apply', 'deleted', handle)
    assert not worker_commit(dependent) and last_child not in resources['dependent']
    resources['primary'][handle]['workerOpen'] = True  # simulated gate drift
    before = len(requests)
    multi('cleanup --apply', handle, 3)
    assert all(method == 'GET' for method, _ in requests[before:])
    resources['primary'][handle]['workerOpen'] = False
    preview = multi('cleanup --dry-run', handle)
    assert preview['phase'] == 'deleting' and preview['cleanupOrder'] == order[-2::-1]
    fault = 'worker-starts'
    assert multi('cleanup --apply', handle, 3)['cleanup'] == 'unresolved'
    assert fault == 'processing' and children(handle)[0] in resources['dependent']
    assert handle in resources['primary']
    fault = 'refuse-primary'
    assert multi('cleanup --apply', handle, 3)['cleanup'] == 'unresolved'
    fault = None
    resources['dependent'][last_child] = dependent
    before = len(requests)
    multi('cleanup --apply', handle, 3)
    assert all(method == 'GET' for method, _ in requests[before:])
    del resources['dependent'][last_child]  # external resolution of late residue
    multi('cleanup --apply', handle)
    multi('cleanup --apply', handle)
    multi('fixture verify-clean', handle)
    assert [(op,k) for op,k,h in changes if h == handle] == (
        [('create', k) for k in order] + [('fence', 'primary')] +
        [('delete', k) for k in reversed(order)])
    assert not worker_commit(dependent)  # missing primary denies delayed delivery
    assert json.dumps(resources, sort_keys=True) == snapshot
    assert resource_sessions == {neighbor: [{'$id': other['sid'], 'userId': neighbor}]}
    assert json.loads(other_path.read_text()) == other
    assert multi('cleanup --dry-run', neighbor)['wouldRevokeSession'] is True
    fault = 'worker-at-end'
    assert multi('cleanup --apply', neighbor, 3)['cleanup'] == 'unresolved'
    assert not any(resources.values()) and multi('fixture pending')['pending'] == [neighbor]
    fault = None
    before = len(requests)
    multi('cleanup --apply', neighbor)
    assert all(method == 'GET' for method, _ in requests[before:])
    assert not any(resources.values()) and not multi('fixture pending')['pending']
    revocations = [path for method, path in requests[concurrent:] if method == 'DELETE' and '/sessions/' in path]
    assert not resource_sessions and revocations == [
        f"/v1/users/{record['actor']}/sessions/{record['sid']}" for record in (own, other)]
    client_read(south, 'second', 401)
    assert not client_sessions and not tenant_memberships
    print('PASS: synthetic application sessions enforce team reads, denial and revocation')
    print('PASS: concurrent actor handoffs reject crossed receipts and preserve the other session')
    interrupt('fixture prepare', 'unconfirmed')
    lost, = multi('fixture pending')['pending']
    before = len(requests)
    multi('fixture prepare', lost, 2)
    multi('cleanup --apply', lost, 3)
    assert len(requests) == before and lost in resources['membership']
    print('PASS: paginated cycles, per-run worker fence, drift, recovery, quarantine and borrowed team')


wire = []

def check_schema(plan, config):
    assert plan['counts'] == dict(collections=20, attributes=90, relationships=13, indexes=29, generatedInverses=4)
    base = '/v1/databases/6468a7756a8261eb8f57/collections'
    expected = {stage: [] for stage in plan['stages']}
    by_id = {table['id']: table for table in plan['tables']}
    for table in plan['tables']:
        path = base + '/' + table['id']
        assert table['permissions'] == [] and table['rowSecurity'] is True and table['enabled'] is True
        expected['collections'].append((base, dict(collectionId=table['id'], name=table['name'], documentSecurity=True, enabled=True)))
        for col in table['columns']:
            body = {k: v for k, v in col.items() if k not in ('type', 'kind', 'format') and v is not None}
            if body.get('max') == 2**63 - 1:
                del body['max']
            if body.get('min') == -2**63:
                del body['min']
            expected['attributes'].append((path + '/attributes/' + col['kind'], body))
        for rel in table['relationships']:
            assert rel['side'] == 'parent' and rel in table['relationshipExpectations']
            if rel['twoWay']:
                inverse = dict(rel, side='child', key=rel['twoWayKey'], twoWayKey=rel['key'], relatedCollection=table['id'])
                assert inverse in by_id[rel['relatedCollection']]['relationshipExpectations']
            body = {k: rel[k] for k in ('key', 'twoWay', 'twoWayKey', 'onDelete') if rel[k] is not None}
            body.update(relatedCollectionId=rel['relatedCollection'], type=rel['relationType'])
            expected['relationships'].append((path + '/attributes/relationship', body))
        for index in table['indexes']:
            expected['indexes'].append((path + '/indexes', {k: index[k] for k in ('key', 'type', 'attributes', 'orders')}))
    for stage, commands in plan['stages'].items():
        for args, (path, body) in zip(commands, expected[stage], strict=True):
            assert args[0] == 'databases' and args[1].startswith('create-') and args[-2] == '--config-file'
            invoke([*sys.argv[1:], *args[:-1], str(config)])
            assert len(wire) == 1
            actual_path, actual = wire.pop()
            if actual.get('permissions') == []:
                del actual['permissions']
            assert actual_path == path and json.dumps(actual, sort_keys=True) == json.dumps(body, sort_keys=True), (stage, args[1], 'schema request mismatch')
    print('PASS: 152 planned Databases requests against loopback')


receipt_rows_by_table = {'items': [], 'links': []}


def test_receipt(env, target, save):
    global fault
    actor = 'synthetic-author'
    receipt = {'version': 1, 'project': 'alternate', 'database': 'synthetic', 'tenant': 'private-space',
               'owner': actor, 'run': 'batch-123', 'rows': {}}
    rules = {}
    for table, rows in receipt_rows_by_table.items():
        field = 'batch' if table == 'items' else 'trace'
        rules[table] = {'runField': field, 'ownerField': 'author', 'tenantField': 'space',
                        'permissions': ['read("user:{owner}")']}
        for i in range(17 if table == 'items' else 1):
            rows.append({'$id': f'private-{i:02}', '$tableId': table, '$databaseId': 'synthetic',
                         '$sequence': str(i + 1), '$updatedAt': '2026-01-01T00:00:00Z',
                         '$permissions': [f'read("user:{actor}")'], field: receipt['run'],
                         'space': receipt['tenant'], 'author': actor})
        receipt['rows'][table] = [r['$id'] for r in rows]

    def verify(expect, expected=0, data=receipt):
        Path('/work/claims.json').write_text(json.dumps(data))
        output = invoke(['/appweval', 'operator', 'verify-fixture', '--config', '/work/alternate.yaml',
                         '--actor', 'fixture-operator', '--receipt', 'claims.json', '--expect', expect], expected, env)
        assert all(v.encode() not in output for v in (actor, 'private-00', receipt['run'], receipt['tenant'], email))
        report = json.loads(output)
        assert not report['liveAllowed']
        if expected == 0:
            assert report['verification'] == 'passed' and report['expect'] == expect and report['tables'] == 2
            assert report['rows'] == (18 if expect == 'present' else 0)
        return report

    start = len(requests)
    verify('present', 2)  # preflight alone never grants row reads
    target['operations'].append('fixture-read')
    target['database'] = {'id': 'synthetic', 'tables': {k: [] for k in rules}}
    target['fixtureRead'] = {'tenant': receipt['tenant'], 'tables': rules}
    save()
    for invalid in [{'project': project}, {'tenant': 'other'}, {'owner': 'fixture-operator'},
                    {'rows': {'items': ['one']}}, {'rows': {**receipt['rows'], 'links': ['one', 'one']}},
                    {'rows': {**receipt['rows'], 'other': ['two']}}, {'command': 'unexpected'}]:
        verify('present', 2, {**receipt, **invalid})
    assert len(requests) == start
    fingerprint = verify('present')['receiptSha256']
    assert re.fullmatch('[a-f0-9]{64}', fingerprint)
    fault = 'receipt-replaced'
    assert verify('present', 2)['reason'] == 'Fixture row changed during verification'
    fault = None
    verify('absent', 2)
    last = receipt_rows_by_table['links'][0]
    for key, wrong in [('space', 'other'), ('author', 'other'), ('$permissions', ['read("any")'])]:
        original = last[key]
        last[key] = wrong
        verify('present', 2)
        last[key] = original
    receipt_rows_by_table['items'].clear()
    last['trace'] = 'moved'
    assert verify('absent', 2)['reason'] == 'Fixture residue detected'  # ID scan
    last.update({'$id': 'unreported', 'trace': receipt['run']})
    assert verify('absent', 2)['reason'] == 'Fixture residue detected'  # run scan
    last['trace'] = 'other-run'
    assert verify('absent')['receiptSha256'] == fingerprint
    assert all(method == 'GET' for method, _ in requests[start:])
    print('PASS: generic supervised receipt checks, scoped reads, pagination, drift and residue')


def test_supervised():
    # Only this namespace trusts the ephemeral loopback certificate. Exercise
    # the production executable, CLI digest check and HTTPS validation intact.
    cert = '/etc/ssl/certs/ca-certificates.crt'
    key = '/tmp/loopback.pem'
    subprocess.run(['/usr/bin/openssl', 'req', '-x509', '-newkey', 'ec', '-pkeyopt',
                    'ec_paramgen_curve:prime256v1', '-nodes', '-days', '1', '-config', '/dev/null',
                    '-subj', '/CN=loopback', '-addext', 'subjectAltName=IP:127.0.0.1',
                    '-keyout', key, '-out', cert], check=True, capture_output=True, timeout=10)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(cert, key)
    env = dict(cli_env, HOME='/home/smoke', APPWRITE_PROJECT_ID='decoy',
               APPWRITE_ENDPOINT='https://127.0.0.1:32722/v1')
    folder = Path(env['HOME']) / '.local/state/appweval'
    folder.mkdir(mode=0o700, parents=True)
    policy = folder / 'targets.yaml'
    policy.touch(mode=0o600)
    primary, alternate = 32723, alternate_port
    targets = {}
    for name, port, org in [(project, primary, 'fixture-org'),
                            (second_project, primary, 'fixture-second-org'),
                            ('alternate', alternate, 'alternate-org')]:
        url = f'https://127.0.0.1:{port}/v1'
        targets[name] = {'endpoint': url, 'organization': org, 'operations': ['preflight']}
        Path(f'/work/{name}.json').write_text(json.dumps({'projectId': name, 'endpoint': url}))
        Path(f'/work/{name}.yaml').write_text(json.dumps({
            'version': 1, 'profiles': {'offline': ['inspect']},
            'appwrite': {'project': name, 'config': name + '.json'},
            'packages': {'client': {'root': '.', 'runner': 'dart'}}}))
    targets[project]['database'] = {'id': 'todo', 'tables': {'tasks': ['create("users")']}}

    def save():
        policy.write_text(json.dumps({'version': 1, 'targets': targets}))

    def check(name, expected=0, operation='preflight'):
        args = ['/appweval', 'operator', operation, '--config', f'/work/{name}.yaml']
        if operation != 'check':
            args.extend(['--actor', 'fixture-operator'])
        output = invoke(args, expected, env)
        assert email.encode() not in output
        report = json.loads(output)
        assert not report['liveAllowed']
        if not expected:
            assert report['developmentProject'] == name
        return report

    save()
    with HTTPServer(('127.0.0.1', primary), Tables) as first, HTTPServer(('127.0.0.1', alternate), Tables) as second:
        for peer in (first, second):
            peer.socket = context.wrap_socket(peer.socket, server_side=True)
            threading.Thread(target=peer.serve_forever, daemon=True).start()
        assert check(project, operation='check')['identity'] == 'not checked'
        terminal(['/appweval', 'login'], env, [], 2)
        assert not requests
        terminal(['/appweval', 'login', '--project', project], env, login_prompts)
        assert signed_in == {primary}
        assert check(project)['resources'] == 'verified configuration'
        args = ['/appweval', 'operator', 'preflight', '--config', f'/work/{project}.yaml']
        reuse = [*args, '--actor', '@saved']
        before = len(requests)
        invoke(reuse, 2, env)  # No implicit fallback to an authenticated account.
        targets[project]['operatorActor'] = 'fixture-operator'
        save()
        invoke(args, 2, env)  # No TTY, no implicit consent.
        terminal(args, env, [(b'euse saved ID', 'c')], 2)
        assert len(requests) == before
        assert b'fixture-operator' not in terminal(args, env, [(b'euse saved ID', 'r')])
        assert b'fixture-operator' not in invoke(reuse, 0, env)
        targets[project]['operatorActor'] = 'different-operator'
        save()
        assert json.loads(invoke(reuse, 2, env))['reason'] == 'Unexpected CLI actor or account status'
        original_policy = policy.read_bytes()
        output = terminal(args, env, [(b'euse saved ID', 'n'), (b'account ID (hidden)', 'fixture-operator')])
        assert b'fixture-operator' not in output and b'different-operator' not in output
        assert policy.read_bytes() == original_policy
        assert check(second_project)['resources'] == 'not configured'
        targets[project]['organization'] = 'fixture-second-org'
        save()
        before = len(requests)
        assert check(project, 2)['reason'] == 'Unexpected CLI project or organization'
        assert all(not path.startswith('/v1/tablesdb') for _, path in requests[before:])
        targets[project]['organization'] = 'fixture-org'
        save()
        before = len(requests)
        check('alternate', 2)
        assert not requests[before:]
        terminal(['/appweval', 'login', '--project', 'alternate'], env, login_prompts)
        assert signed_in == {primary, alternate}
        check('alternate')
        test_receipt(env, targets['alternate'], save)
        terminal(['/appweval', 'logout', '--project', 'alternate'], env, [])
        assert signed_in == {primary}
        targets[project]['database']['tables']['tasks'] = []
        save()
        assert check(project, 2)['reason'] == 'Unexpected CLI table or access policy'
        del targets[project]
        save()
        before = len(requests)
        assert check(project, 2)['reason'] == 'Development project not allowlisted'
        assert len(requests) == before
        check(second_project)
        terminal(['/appweval', 'logout', '--project', second_project], env, [])
        assert not signed_in
        check(second_project, 2)
        assert all(method == 'GET' or path.startswith('/v1/account/sessions/') for method, path in requests)
        for peer in (first, second):
            peer.shutdown()
    requests.clear()
    print('PASS: supervised HTTPS login, runtime targets, endpoint isolation, policy reload and logout')


Path('/tmp/rows-home').mkdir(mode=0o700)
Path('/tmp/rows-work').mkdir(mode=0o700)
test_supervised()
with HTTPServer(('127.0.0.1', 32721), Tables) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    probe = [*sys.argv[1:], 'project', 'get', '--raw']
    target = dict(cli_env, APPWRITE_PROJECT_ID=project, APPWRITE_ENDPOINT=endpoint)
    invoke(probe, 1, dict(target, APPWRITE_API_KEY='not-a-key'))
    assert not requests
    terminal([*sys.argv[1:], 'login', '--endpoint', endpoint], cli_env, login_prompts)
    assert signed_in and json.loads(invoke(probe, env=target))['$id'] == project
    before = len(requests)
    invoke(probe, 1, dict(target, APPWRITE_ENDPOINT='http://127.0.0.1:32722/v1'))
    assert len(requests) == before
    # The test runner must discard conflicting ambient selectors and any
    # checkout configuration; project headers are checked by the peer.
    root = Path('/work/appwrite')
    root.mkdir()
    shared = root / 'functions.json'
    shared.write_text('[]')
    dev = root / 'dev.config.json'
    second = root / 'second.config.json'
    prod = root / 'prod.config.json'
    config = {'projectId': project, 'endpoint': endpoint, 'includes': {'functions': './functions.json'}}
    prod.write_text(json.dumps(dict(config, projectId='wrong-project')))
    Path('/work/appwrite.config.json').write_bytes(prod.read_bytes())
    before = len(requests)
    dev.write_bytes(prod.read_bytes())
    fixture('fixture prepare', expected=2)
    assert len(requests) == before
    dev.write_text(json.dumps(config))
    if Path('/schema-wire.json').exists():
        check_schema(json.loads(Path('/schema-wire.json').read_text())['schema'], dev)
    second.write_text(json.dumps({'projectId': second_project, 'endpoint': endpoint}))
    originals = {file: file.read_bytes() for file in (dev, second, prod, shared, Path('/work/appwrite.config.json'))}
    cli_env.update(APPWRITE_PROJECT_ID='wrong-project', APPWRITE_ENVIRONMENT_ID='wrong-environment',
                   APPWRITE_ENDPOINT='http://127.0.0.1:32722/v1', APPWRITE_CONFIG_FILE='/work/appwrite.config.json')
    before = len(requests)
    assert fixture('fixture preflight')['identity'] == 'verified test peer'
    assert requests[before:] and all(method == 'GET' for method, _ in requests[before:])
    before = len(requests)
    second_identity = invoke(['/fixtures', 'identity-second', '--json'])
    assert json.loads(second_identity)['identity'] == 'verified second test peer'
    second_requests = requests[before:]
    assert second_requests and all(method == 'GET' for method, _ in second_requests)
    assert ('GET', '/v1/project') in second_requests
    assert ('GET', '/v1/account') in second_requests
    for identity_fault in ('actor', 'team', 'expired'):
        fault = identity_fault
        before = len(requests)
        invoke(['/fixtures', 'identity-second', '--json'], expected=2)
        assert requests[before:] and all(method == 'GET' for method, _ in requests[before:])
    fault = 'expired'
    before = len(requests)
    fixture('fixture preflight', expected=2)
    fixture('fixture prepare', expected=2)
    assert ('GET', '/v1/account') in requests[before:]
    assert all(method == 'GET' and path in ('/v1/account', '/v1/health/version')
               for method, path in requests[before:])
    assert not created and not fixture('fixture pending')['pending']
    for fault in ('actor', 'inactive', 'project', 'team', 'worker', 'public', 'database', 'disabled-db', 'disabled', 'insecure', 'grants', 'receipt-grant'):
        fixture('fixture preflight', expected=2)
        fixture('fixture prepare', expected=2)
        assert not created and not fixture('fixture pending')['pending']
    fault = None
    assert fixture('fixture plan')['owned'] == ['task'] and not created
    test_session_commands(dev)
    test_resources()
    fault = 'inactive'
    assert 'cleanup' not in fixture('fixture cycle', expected=2)
    assert not created
    for fault in (None, None, 'verification-read', 'failed-delete'):
        mode = fault
        result = fixture('fixture cycle', expected={None: 0, 'verification-read': 2, 'failed-delete': 3}[mode])
        assert result['verification'] == ('failed' if mode == 'verification-read' else 'passed')
        assert result['cleanupPreview'] == ['task']
        assert result['cleanup'] == ('unresolved' if mode == 'failed-delete' else 'verified')
        if mode == 'failed-delete':
            fault = None
            fixture('cleanup --apply', result['fixture'])
        assert rows == {'other': foreign}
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
    # Interrupt a cycle after allocation, after the remote delete and after
    # the first absence checkpoint. No report/handle survives the exit.
    neighbor = fixture('fixture prepare')['fixture']
    snapshot = json.dumps(rows[neighbor[3:]], sort_keys=True)
    for stop, phase, remaining in [('ready', 'ready', 1), ('deleted', 'cleaning', 0),
                                   ('checking', 'checking', 0)]:
        invoke(['/fixtures', 'fixture', 'cycle', '--json'], 77,
               dict(cli_env, FIXTURE_TEST_STOP=stop))
        handle, = set(fixture('fixture pending')['pending']) - {neighbor}
        row_id = handle[3:]
        assert created.count(row_id) == 1 and deleted.count(row_id) == 1 - remaining
        before = len(requests)
        preview = fixture('cleanup --dry-run', handle)
        assert preview['phase'] == phase and preview['remaining'] == remaining
        assert preview['cleanupOrder'] == ['task'] * remaining
        assert 'cleanup' not in preview and fixture('fixture pending')['pending'] == sorted([neighbor, handle])
        assert all(method == 'GET' for method, _ in requests[before:])
        if stop == 'checking':
            # Even an exact replay of the original row is not ours to delete
            # once the journal records its absence.
            rows[row_id] = last_deleted.copy()
            fixture('cleanup --dry-run', handle, 2)
            fixture('cleanup --apply', handle, 3)
            assert deleted.count(row_id) == 1 and rows.pop(row_id) == last_deleted
        assert fixture('cleanup --apply', handle)['cleanup'] == 'verified'
        fixture('fixture verify-clean', handle)
        assert deleted.count(row_id) == 1 and row_id not in rows and rows['other'] == foreign
        assert fixture('fixture pending')['pending'] == [neighbor]
        assert json.dumps(rows[neighbor[3:]], sort_keys=True) == snapshot
    fixture('fixture verify', neighbor)
    fixture('cleanup --apply', neighbor)
    assert rows == {'other': foreign} and not fixture('fixture pending')['pending']
    handle = fixture('fixture prepare')['fixture']
    row = rows[handle[3:]]
    other = fixture('fixture prepare')['fixture']
    assert fixture('fixture pending')['pending'] == sorted([handle, other])
    assert row['ownerId'] != rows[other[3:]]['ownerId']
    fixture('fixture cycle', handle, 2)
    for fault in ('expired', 'actor', 'project', 'team', 'worker', 'public'):
        start = len(requests)
        assert fixture('cleanup --apply', handle, 3)['cleanup'] == 'unresolved'
        assert not any(path.startswith(base) for _, path in requests[start:])
        assert handle[3:] not in deleted
    fault = None
    for run_id, task_id in [(handle, 'different-task'), ('different-run', handle[3:])]:
        receipt_rows.append({'$id': 'foreign', 'ownerId': row['ownerId'], 'runId': run_id, 'taskId': task_id})
        fixture('cleanup --apply', handle, 3)
        assert handle[3:] not in deleted and len(receipt_rows) == 1
        receipt_rows.clear()
    rows['extra'] = {**row, '$id': 'extra'}
    fixture('cleanup --apply', handle, 3)
    assert handle[3:] not in deleted
    del rows['extra']
    row['$permissions'].reverse()
    fixture('fixture verify', handle)
    for field, changed in [('ownerId', 'other'), ('$sequence', '999'), ('$permissions', []),
                           ('$permissions', row['$permissions'][:2] + ['delete("any")']),
                           ('$createdAt', '2026-01-02T12:00:00Z'), ('$updatedAt', '2026-01-02T12:00:00Z')]:
        original = row[field]
        row[field] = changed
        fixture('cleanup --apply', handle, 3)
        assert handle[3:] not in deleted
        row[field] = original
    fixture('cleanup --apply', handle)
    fixture('fixture verify', other)
    fault = 'late-receipt'
    assert fixture('cleanup --apply', other, 3)['cleanup'] == 'unresolved'
    assert receipt_rows and other in fixture('fixture pending')['pending']
    receipt_rows.clear()  # simulate externally resolved residue, not adapter deletion
    fault = None
    fixture('cleanup --apply', other)
    assert deleted.count(other[3:]) == 1
    fault = 'lost-create'
    lost = fixture('fixture cycle', expected=3)
    assert lost['cleanup'] == 'unresolved'
    handle = lost['fixture']
    fault = None
    fixture('fixture prepare', handle, 2)
    fixture('cleanup --apply', handle, 3)
    assert created.count(handle[3:]) == 1 and handle[3:] not in deleted
    assert fixture('fixture pending')['pending'] == [handle] and rows['other'] == foreign
    assert all(path.read_bytes() == original for path, original in originals.items())
    invoke([*sys.argv[1:], 'logout', '--force'], env=target)
    assert not signed_in
    before = len(requests)
    invoke(probe, 1, target)
    invoke(['/fixtures', 'identity-second', '--json'], expected=2)
    fixture('fixture preflight', expected=2)
    fixture('fixture prepare', expected=2)
    assert len(requests) == before
    server.shutdown()
print('PASS: one isolated interactive CLI login, two projects and organizations, fixture cycles, recovery and logout')
