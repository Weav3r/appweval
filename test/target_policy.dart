import 'dart:convert';
import 'package:appweval/src/fixtures.dart';
import 'package:appweval/src/operator_policy.dart';
import 'package:appweval/src/target_policy.dart';

void refuses(void Function() action) {
  try {
    action();
  } on FormatException {
    return;
  }
  throw StateError('Invalid policy or target proof was accepted');
}

void checkResourcePolicy() {
  const policy = '''
version: 1
targets:
  inventory-demo:
    endpoint: https://inventory.invalid/v1
    organization: warehouse
    operatorActor: test-operator
    operations: [preflight]
    database:
      id: stock
      tables: {bins: ['read("users")'], audit: []}
    functions:
      counter:
        runtime: node-22
        deployment: build-2
        execute: ['team:inspectors']
        events: []
        scopes: [rows.read, tables.read]
  plain:
    endpoint: https://another.invalid/v1
    organization: org
    operations: [identity]
''';
  for (final (from, to) in [
    ('https://', 'http://'),
    ('inventory.invalid', 'user@inventory.invalid'),
    ('/v1', '/v1?override'),
    ('plain:', 'inventory-demo:'),
    ('test-operator', 'null'),
    ('test-operator', '"@saved"'),
    ('test-operator', 'bad id'),
    ('test-operator', '123'),
    ('[preflight]', '[identity]'),
    ('[identity]', '[identity, identity]'),
    ('[identity]', '[fixtures]'),
    ('[identity]', '[schema-apply]'),
    ('[identity]', '[push]'),
    ('[identity]', '[]'),
    ('tables.read', 'rows.read'),
    ('deployment:', 'unknown:'),
    ('organization: warehouse', 'organization: warehouse\n    key: forbidden'),
    ('inventory-demo:', 'appweval-todo:'),
  ]) {
    refuses(() => parseOperatorPolicy(policy.replaceFirst(from, to)));
  }
  final saved = parseOperatorPolicy(policy);
  if (saved['inventory-demo']!.operatorActor != 'test-operator' ||
      saved['plain']!.operatorActor != null) {
    throw StateError('Operator selection escaped its project');
  }
  final inventory = policy.replaceFirst(
    'operations: [preflight]',
    '''operations: [preflight, fixture-read]
    fixtureRead:
      tenant: synthetic
      tables:
        bins: {runField: batch, ownerField: author, tenantField: space, permissions: []}''',
  );
  if (parseOperatorPolicy(
        inventory,
      )['inventory-demo']!.fixtureRead?.tables.length !=
      1) {
    throw StateError('Missing fixture read policy');
  }
  for (final (from, to) in [
    ('ownerField: author', 'ownerField: batch'),
    ('tenantField: space', 'tenantField: \$id'),
    ('bins: {runField', 'other: {runField'),
    ('permissions: []', 'permissions: [read, read]'),
    ('[preflight, fixture-read]', '[preflight]'),
    ('[preflight, fixture-read]', '[fixture-read]'),
  ]) {
    refuses(() => parseOperatorPolicy(inventory.replaceFirst(from, to)));
  }
  final grants = parseOperatorPolicy(policy);
  final target = grants['inventory-demo']!.target;
  if (grants.length != 2 ||
      grants['plain']!.endpoint != 'https://another.invalid/v1' ||
      grants['plain']!.operations.contains('preflight'))
    throw StateError('Crossed target policy');
  // Runtime registration does not install a compiled mutation adapter.
  refuses(() => reviewedTarget(target.project));
  final calls = <String>[];
  String? fault;
  ({int exit, String output}) read(List<String> args) {
    final command = args.join(' ');
    calls.add(command);
    final response = switch (command) {
      'functions get --function-id counter --raw' => {
        r'$id': 'counter',
        'enabled': true,
        'runtime': 'node-22',
        'deploymentId': fault == 'deployment' ? 'other' : 'build-2',
        'execute': ['team:inspectors'],
        'events': [if (fault == 'event') 'unexpected'],
        'scopes': [
          'tables.read',
          fault == 'duplicate' ? 'tables.read' : 'rows.read',
        ],
      },
      'tablesdb get --database-id stock --raw' => {
        r'$id': 'stock',
        'enabled': fault != 'disabled',
      },
      'tablesdb get-table --database-id stock --table-id bins --raw' ||
      'tablesdb get-table --database-id stock --table-id audit --raw' => {
        r'$id': args[5],
        'enabled': true,
        'rowSecurity': true,
        'databaseId': fault == 'parent' ? 'other' : 'stock',
        r'$permissions': [
          if (args[5] == 'bins' || fault == 'extra') 'read("users")',
        ],
      },
      _ => throw StateError('Unexpected resource operation'),
    };
    return (exit: 0, output: jsonEncode(response));
  }

  checkCliResources(read, grants['plain']!.target);
  if (calls.isNotEmpty)
    throw StateError('Identity-only target inspected resources');
  checkCliResources(read, target);
  if (calls.toSet().length != 4 || calls.length != 4)
    throw StateError('Missing resource check');
  for (fault in [
    'deployment',
    'event',
    'duplicate',
    'disabled',
    'parent',
    'extra',
  ]) {
    refuses(() => checkCliResources(read, target));
  }
}

void checkTargetPolicy() {
  checkResourcePolicy();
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
    operations: [read, fixture.create, fixture.delete]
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
  final school = text.replaceFirst('  dev:', '  school-report:');
  final rfg = text
      .substring(text.indexOf('  dev:'))
      .replaceFirst('dev:', 'rfg:')
      .replaceFirst('project: example', 'project: other');
  checkPilotPolicies(school + rfg, now);
  refuses(() => checkPilotPolicies(school, now));
  refuses(() => checkPilotPolicies(text + rfg, now));
  refuses(() => checkPilotPolicies(school + rfg, DateTime.utc(2030)));
  refuses(
    () => checkPilotPolicies(
      school +
          rfg
              .replaceFirst('other', 'example')
              .replaceFirst('synthetic.invalid', 'second.invalid'),
      now,
    ),
  );
  for (final op in fixtureOperations) {
    final restricted = rfg.replaceFirst(
      '[read, fixture.create, fixture.delete]',
      '[${fixtureOperations.where((item) => item != op).join(', ')}]',
    );
    refuses(() => checkPilotPolicies(school + restricted, now));
  }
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
  policy.verify('fixture.delete', good, now);
  for (final permissions in [
    'read, fixture.create',
    'fixture.create, fixture.delete',
    'read',
  ]) {
    final incomplete = TargetPolicy.parse(
      text.replaceFirst('read, fixture.create, fixture.delete', permissions),
      'dev',
    );
    refuses(() => incomplete.verify('fixture.create', good, now));
    refuses(() => incomplete.verify('fixture.delete', good, now));
  }
  final recovery = TargetPolicy.parse(
    text.replaceFirst(
      'read, fixture.create, fixture.delete',
      'read, fixture.delete',
    ),
    'dev',
  );
  recovery.verify('fixture.delete', good, now);
  refuses(() => recovery.verify('fixture.create', good, now));
  refuses(
    () => TargetPolicy.parse(
      school + rfg,
      'rfg',
    ).verify('fixture.create', good, now),
  );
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
