"""Offline synthetic client. No endpoint, credential files or external processes."""
import hashlib
import json
import re
import secrets
import time


class Pending(Exception):
    pass


def require(condition):
    if not condition:
        raise Pending('actor ownership or retirement unresolved')


class Peer:
    def __init__(self):
        self.uid = 'actor-' + secrets.token_hex(12)
        self.email = self.uid + '@example.invalid'
        self.users = []
        self.sessions = []
        self.verifier = None

    def register(self, password):
        require(not self.users)
        self.verifier = hashlib.sha256(password).digest()
        user = {'$id': self.uid, 'email': self.email, 'status': True, 'labels': [],
                '$createdAt': '2026-01-01T00:00:00Z'}
        self.users.append(user)
        return user.copy()

    def login(self, password):
        require(self.verifier == hashlib.sha256(password).digest())
        session = {'$id': secrets.token_hex(12), 'userId': self.uid}
        self.sessions.append(session)
        return session.copy()

    def current_user(self, session):
        require(session in self.sessions)
        return self.users[0]['$id']

    def revoke(self, sid):
        self.sessions.remove({'$id': sid, 'userId': self.uid})

    def retire(self):
        require(not self.sessions)
        self.users.clear()
        self.verifier = None

    def inventory(self, kind):
        rows = getattr(self, kind)
        return {'total': len(rows), kind: [row.copy() for row in rows]}


def rows(inventory, kind):
    page = inventory(kind)
    records = page.get(kind)
    require(isinstance(records, list) and type(page.get('total')) is int and
            page['total'] == len(records) <= 1)
    return records


def identity(user):
    return hashlib.sha256(json.dumps(user, sort_keys=True).encode()).hexdigest()


def recover(uid, journal, inventory, revoke, retire, save):
    # Only non-secret IDs and a digest cross the restart boundary.
    require(isinstance(journal, dict) and set(journal) == {'uid', 'digest', 'sid', 'phase'} and
            journal['uid'] == uid and journal['phase'] in ('revoking', 'deleting', 'clean'))
    for field, pattern in [('uid', 'actor-[a-f0-9]{24}'), ('sid', '[a-f0-9]{24}'),
                           ('digest', '[a-f0-9]{64}')]:
        require(isinstance(journal[field], str) and re.fullmatch(pattern, journal[field]))

    def owned(users):
        require(len(users) == 1 and users[0].get('$id') == uid and
                identity(users[0]) == journal['digest'])

    users = rows(inventory, 'users')
    if journal['phase'] == 'clean':
        require(not users)
        return
    if journal['phase'] == 'revoking':
        owned(users)
        sessions = rows(inventory, 'sessions')
        if sessions:
            require(sessions == [{'$id': journal['sid'], 'userId': uid}])
            revoke(journal['sid'])
        require(not rows(inventory, 'sessions'))
        journal = dict(journal, phase='deleting')
        save(journal)
        users = rows(inventory, 'users')
    if users:
        owned(users)
        require(not rows(inventory, 'sessions'))
        retire()
    require(not rows(inventory, 'users'))
    save(dict(journal, phase='clean'))


def rehearse(client, inventory, revoke, retire, clock=time.monotonic, save=lambda record: None):
    require(not rows(inventory, 'users'))
    password = secrets.token_bytes(32).hex().encode('ascii')
    try:
        user = client.register(password)
        require(user['$id'] == client.uid and user['email'] == client.email and
                user['status'] is True and user['labels'] == [] and user['$createdAt'])
        require(rows(inventory, 'users') == [user])
        require(not rows(inventory, 'sessions'))
        deadline = clock() + 60
        session = client.login(password)
    finally:
        del password
    require(session['userId'] == client.uid and session['$id'])
    require(rows(inventory, 'sessions') == [session])
    usable = clock() < deadline
    if usable:
        require(client.current_user(session) == client.uid)
    # Even a timed-out login must be retired. Never adopt a second session.
    journal = dict(uid=client.uid, digest=identity(user), sid=session['$id'], phase='revoking')
    save(journal)
    recover(client.uid, journal, inventory, revoke, retire, save)
    return usable


class Interrupted(Exception):
    pass


def interrupted_cycle(peer, inventory, revoke, retire, stop, drift=None):
    snapshots = []
    mutations = []

    def checkpoint(stage):
        if stage == stop:
            raise Interrupted

    def save(record):
        assert set(record) == {'uid', 'digest', 'sid', 'phase'}
        snapshots.append(json.dumps(record))
        checkpoint(record['phase'])

    def revoke_once(sid):
        mutations.append('session')
        revoke(sid)
        checkpoint('revoked')

    def retire_once():
        mutations.append('account')
        retire()
        checkpoint('deleted')

    try:
        rehearse(peer, inventory, revoke_once, retire_once, save=save)
    except Interrupted:
        pass
    else:
        raise AssertionError('missed interruption')
    if drift:
        before = mutations.copy()
        record = json.loads(snapshots[-1])
        drift(peer, record)
        try:
            recover(peer.uid, record, inventory, revoke_once, retire_once, save)
        except Pending:
            assert mutations == before
            return
        raise AssertionError('unsafe recovery')
    for _ in range(2):
        recover(peer.uid, json.loads(snapshots[-1]), inventory, revoke_once, retire_once, save)
    assert mutations == ['session', 'account']
    assert [json.loads(item)['phase'] for item in snapshots] == ['revoking', 'deleting', 'clean']
    assert not peer.users and not peer.sessions and peer.verifier is None


def test_memory():
    for stage in ('revoking', 'revoked', 'deleting', 'deleted', 'clean'):
        peer = Peer()
        interrupted_cycle(peer, peer.inventory, peer.revoke, peer.retire, stage)
    for stage, drift in [
        ('revoking', lambda p, j: j.update(uid='actor-' + '0' * 24)),
        ('revoking', lambda p, j: j.update(phase='unknown')),
        ('revoking', lambda p, j: p.sessions[0].update(userId='other')),
        ('revoked', lambda p, j: p.users.clear()),
        ('deleting', lambda p, j: p.sessions.append({'$id': 'late', 'userId': p.uid})),
        ('deleting', lambda p, j: p.users[0].update(status=False)),
        ('deleted', lambda p, j: p.users.append({'$id': p.uid})),
        ('clean', lambda p, j: p.users.append({'$id': p.uid})),
    ]:
        peer = Peer()
        interrupted_cycle(peer, peer.inventory, peer.revoke, peer.retire, stage, drift)
    print('PASS: retirement interruption, lost acknowledgements, replay and drift refusals')

    for elapsed in (1, 60, 61):
        peer = Peer()
        clock = iter((0, elapsed)).__next__
        if elapsed >= 60:
            def forbidden(session):
                raise AssertionError('expired session was used')
            peer.current_user = forbidden
        assert rehearse(peer, peer.inventory, peer.revoke, peer.retire, clock) == (elapsed < 60)
        assert not peer.users and not peer.sessions and peer.verifier is None

    for fault in ('collision', 'identity', 'extra', 'partial', 'replaced', 'stuck'):
        peer = Peer()
        if fault == 'collision':
            peer.users.append({'$id': peer.uid})

        def inventory(kind):
            page = peer.inventory(kind)
            if kind == 'users' and peer.users:
                if fault == 'identity':
                    page[kind][0]['email'] = 'other@example.invalid'
                if fault == 'replaced' and peer.sessions:
                    page[kind][0]['$createdAt'] = '2026-02-01T00:00:00Z'
            if kind == 'sessions' and peer.sessions:
                if fault == 'extra' and len(peer.sessions) == 1:
                    peer.sessions.append({'$id': 'unknown', 'userId': peer.uid})
                    return peer.inventory(kind)
                if fault == 'partial':
                    page['total'] += 1
            return page

        try:
            rehearse(peer, inventory, lambda sid: None if fault == 'stuck' else peer.revoke(sid), peer.retire)
        except Pending:
            assert peer.users and len(peer.sessions) == (0 if fault in ('collision', 'identity') else
                                                       2 if fault == 'extra' else 1)
        else:
            raise AssertionError(fault)
    print('PASS: synthetic login, deadline, ownership refusals and verified retirement in memory')


if __name__ == '__main__':
    if not __debug__:
        raise SystemExit('Run with assertions enabled')
    test_memory()
