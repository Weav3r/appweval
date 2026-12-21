"""Offline synthetic client. No endpoint, credential files or external processes."""
import hashlib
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


def rehearse(client, inventory, revoke, retire, clock=time.monotonic):
    def check(kind, expected):
        page = inventory(kind)
        require(page.get('total') == len(expected) and page.get(kind) == expected)

    check('users', [])
    password = secrets.token_bytes(32).hex().encode('ascii')
    try:
        user = client.register(password)
        require(user['$id'] == client.uid and user['email'] == client.email and
                user['status'] is True and user['labels'] == [] and user['$createdAt'])
        check('users', [user])
        check('sessions', [])
        deadline = clock() + 60
        session = client.login(password)
    finally:
        del password
    require(session['userId'] == client.uid and session['$id'])
    check('sessions', [session])
    usable = clock() < deadline
    if usable:
        require(client.current_user(session) == client.uid)
    # Even a timed-out login must be retired. Never adopt a second session.
    check('users', [user])
    check('sessions', [session])
    revoke(session['$id'])
    check('sessions', [])
    check('users', [user])
    retire()
    check('users', [])
    return usable


def test_memory():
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
