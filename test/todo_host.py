"""Exercise static host checks only inside todo_key.sh's disposable filesystem."""
import json
from pathlib import Path
import shutil
import subprocess


def verify_host():
    system = Path('/etc/systemd/system')
    name = 'appweval-todo-egress.service'
    folder = system / (name + '.d')
    folder.mkdir(parents=True)
    for src in Path('/tmp/units').glob('appweval-todo-egress.*'):
        shutil.copyfile(src, system / src.name)
    rule = folder / '10-address.conf'
    pin = Path('/etc/appweval-todo.hosts')
    trust = Path('/etc/appweval/todo-ca.pem')
    users = Path('/etc/passwd')
    reader = 'appweval-reader:x:456:456::/nonexistent:/usr/bin/nologin\n'
    address = '192.0.2.14'
    pin.write_text(address + ' todo-lab.invalid\n')
    allow = '[Service]\nIPAddressAllow=' + address + '\n'
    rule.write_text(allow)
    users.write_text(reader)

    def check(*blocked):
        result = subprocess.run(['/usr/local/libexec/appweval', 'fixture', 'preflight',
                                 '--todo', '--host', '--json'], capture_output=True, timeout=5)
        assert not result.stderr
        assert not any(item.encode() in result.stdout for item in (address, 'todo-lab.invalid', 'CERTIFICATE'))
        report = json.loads(result.stdout)
        assert report['runtimeProof'] == 'not verified' and report['liveAllowed'] is False
        assert report['scope'] == 'todo-host-static-only'
        failed = {k for k, v in report['hostChecks'].items() if v != 'ok'}
        assert failed == set(blocked), failed
        assert result.returncode == (2 if blocked else 0)

    check()
    policy = Path('/etc/appweval/targets.yaml')
    templates = Path('/templates')
    original = policy.read_bytes()
    example = (templates / 'targets.yaml.example').read_text()
    policy.write_text(example)
    check('policy', 'addressPin', 'relayAllowRule')
    for placeholder, value in {
        'fixture-operator-id': 'test', 'verified-client-id': 'app',
        'verified-database-runtime-id': 'db', 'verified-worker-id': 'job',
        'UTC timestamp with milliseconds ending in Z': '2099-01-01T00:00:00.000Z',
    }.items():
        example = example.replace('<' + placeholder + '>', value)
    policy.write_text(example)
    pin.write_text((templates / 'appweval-todo.hosts.example').read_text().replace('<verified-ip>', address))
    rule.write_text((templates / '10-address.conf.example').read_text().replace('<verified-ip>', address))
    check()
    policy.write_bytes(original)
    check('addressPin', 'relayAllowRule')
    pin.write_text(address + ' todo-lab.invalid\n')
    rule.write_text('[Service]\nIPAddressAllow=any\n')
    check('relayAllowRule')
    rule.write_text(allow)
    extra = folder / '20-extra.conf'
    extra.write_text('[Service]\nIPAddressAllow=any\n')
    check('relayAllowRule')
    extra.unlink()
    pin.chmod(0o666)
    check('addressPin', 'relayAllowRule')
    pin.chmod(0o644)
    pem = trust.read_bytes()
    trust.write_text('-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n')
    check('trustFile')
    trust.write_bytes(pem)
    users.write_text('appweval-reader:x:0:0::/root:/bin/sh\n')
    (system / name).write_text('[Service]\nExecStart=/usr/bin/true\n')
    check('localReader', name + ':reviewed')
    users.write_text(reader)
    shutil.copyfile(Path('/tmp/units') / name, system / name)
    check()
