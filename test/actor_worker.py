"""Sandbox-only retirement worker. The parent owns the simulated backend and CLI."""
import json
import os
from pathlib import Path
import runpy
import sys
import tempfile


if (__file__ != '/actor_worker.py' or not __debug__ or Path.cwd() != Path('/work') or
        [line.split(':')[0].strip() for line in Path('/proc/net/dev').read_text().splitlines()[2:]] != ['lo']):
    sys.exit('Run through test/appwrite_cli.sh in its private namespace')

model = runpy.run_path('/actor_rehearsal.py')
checkpoint = Path('retirement.json')


def request(action, value=None):
    print(json.dumps([action, value]), flush=True)
    return json.loads(input())


def save(record):
    with tempfile.NamedTemporaryFile(dir='.', delete=False) as pending:
        pending.write(json.dumps(record).encode())
        pending.flush()
        os.fsync(pending.fileno())
    os.replace(pending.name, checkpoint)
    directory = os.open('.', os.O_DIRECTORY | os.O_RDONLY)
    try:
        os.fsync(directory)
    finally:
        os.close(directory)
    request('saved', record['phase'])


uid, initial = json.loads(input())
if initial is not None:
    assert not checkpoint.exists() and initial['phase'] == 'revoking'
    save(initial)
record = json.loads(checkpoint.read_bytes())
model['recover'](uid, record, lambda kind: request('inventory', kind),
                 lambda sid: request('revoke', sid), lambda: request('retire'), save)
request('done')
