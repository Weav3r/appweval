import 'package:appweval/src/target_policy.dart';

void refuses(void Function() action) {
  try {
    action();
  } on FormatException {
    return;
  }
  throw StateError('Invalid policy or target proof was accepted');
}

void checkTargetPolicy() {
  const text = '''
version: 1
targets:
  dev:
    environment: dedicated-test
    endpoint: https://synthetic.invalid/v1
    project: example
    database: test-db
    tenant: tenant-a
    actor: actor-a
    runtimes: {client: app, database: db, function: fn, worker: job}
    operations: [read, fixture.create]
    expires: '2030-01-01T00:00:00.000Z'
''';
  const identity = {
    'environment': 'dedicated-test',
    'endpoint': 'https://synthetic.invalid/v1',
    'project': 'example',
    'database': 'test-db',
    'tenant': 'tenant-a',
    'actor': 'actor-a',
  };
  final now = DateTime.utc(2029, 12, 31, 12);
  final policy = TargetPolicy.parse(text, 'dev');
  for (final invalid in [
    'version: 1\ntargets: {}',
    text.replaceFirst('dedicated-test', 'production'),
    text.replaceFirst('https://', 'http://'),
    text.replaceFirst('synthetic.invalid', 'user:pass@synthetic.invalid'),
    text.replaceFirst('example', "''"),
    text.replaceFirst('fixture.create', 'schema.reset'),
    text.replaceFirst('tenant: tenant-a', 'tenant: null'),
    text.replaceFirst('worker: job', 'other: job'),
    text.replaceFirst('.000Z', '.000'),
    '${text}    key: secret-canary',
    text +
        text.substring(text.indexOf('  dev:')).replaceFirst('dev:', 'other:'),
  ]) {
    refuses(() => TargetPolicy.parse(invalid, 'dev'));
  }
  refuses(() => TargetPolicy.parse(text, 'unapproved'));
  final good = <String, Observation>{
    for (final e in const {
      'client': 'app',
      'database': 'db',
      'function': 'fn',
      'worker': 'job',
    }.entries)
      e.key: (identity: identity, runtime: e.value, observedAt: now),
  };
  policy.verify('read', good, now);
  policy.verify('fixture.create', good, now);
  refuses(() => policy.verify('fixture.delete', good, now));
  refuses(() => policy.checkExpiry(DateTime.utc(2030)));
  refuses(
    () => policy.verify('read', good, now.add(const Duration(minutes: 2))),
  );
  refuses(
    () => policy.verify('read', good, now.subtract(const Duration(seconds: 1))),
  );
  for (final role in good.keys) {
    refuses(() => policy.verify('read', {...good}..remove(role), now));
    final mismatched = {
      ...good,
      role: (identity: identity, runtime: 'other', observedAt: now),
    };
    refuses(() => policy.verify('fixture.create', mismatched, now));
    for (final key in identity.keys) {
      for (final changed in [
        {...identity}..remove(key),
        {...identity, key: 'production'},
      ]) {
        final observations = {
          ...good,
          role: (
            identity: changed,
            runtime: good[role]!.runtime,
            observedAt: now,
          ),
        };
        refuses(() => policy.verify('fixture.create', observations, now));
      }
    }
  }
}
