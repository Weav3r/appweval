import 'dart:io';
import 'package:yaml/yaml.dart';
import 'config.dart';
import 'target_policy.dart';

typedef FixtureTableRead = ({
  String runField,
  String ownerField,
  String tenantField,
  Set<String> permissions,
});

typedef FixtureReadPolicy = ({
  String tenant,
  Map<String, FixtureTableRead> tables,
});

typedef OperatorGrant = ({
  String? operatorActor,
  FixtureReadPolicy? fixtureRead,
  String endpoint,
  ReviewedTarget target,
  Set<String> operations,
});

// This is the operator's policy, never a path supplied by a checkout or flag.
Map<String, OperatorGrant> operatorPolicy(Iterable<String> roots) {
  final home = Platform.environment['HOME'];
  if (home == null ||
      !home.startsWith('/') ||
      Directory(home).resolveSymbolicLinksSync() != home) {
    block('Private home required');
  }
  final dir = local(home, '.local/state/appweval');
  final path = local(dir, 'targets.yaml');
  for (final root in {...roots, Directory.current.resolveSymbolicLinksSync()}) {
    if (path.startsWith('$root/') || root == '/')
      block('Operator policy must be outside the checkout');
  }
  for (
    var parent = Directory(dir);
    parent.path != '/';
    parent = parent.parent
  ) {
    if (FileSystemEntity.typeSync('${parent.path}/.git', followLinks: false) !=
        FileSystemEntityType.notFound) {
      block('Operator policy must be outside a Git worktree');
    }
  }
  if (!FileSystemEntity.isFileSync(path))
    block('Missing private operator targets.yaml');
  final owner = Process.runSync('/usr/bin/id', [
    '-u',
  ], includeParentEnvironment: false);
  final stat = Process.runSync('/usr/bin/stat', [
    '-c',
    '%u:%a:%h',
    '--',
    dir,
    path,
  ], includeParentEnvironment: false);
  final uid = (owner.stdout as String).trim();
  final lines = (stat.stdout as String).trim().split('\n');
  if (owner.exitCode != 0 ||
      stat.exitCode != 0 ||
      lines.length != 2 ||
      !lines.first.startsWith('$uid:700:') ||
      lines.last != '$uid:600:1') {
    block('Expected private operator directory (0700) and policy (0600)');
  }
  return parseOperatorPolicy(readSmall(path));
}

String _id(Object? value) {
  if (value is! String ||
      !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,35}$').hasMatch(value)) {
    block('Invalid operator policy ID');
  }
  return value;
}

Set<String> _strings(Object? values) {
  if (values is! List ||
      values.length > 100 ||
      values.any(
        (v) =>
            v is! String ||
            v.isEmpty ||
            v.length > 256 ||
            v.contains(RegExp(r'[\x00-\x1f]')),
      ) ||
      values.toSet().length != values.length)
    block('Invalid operator policy list');
  return values.cast<String>().toSet();
}

Map _entries(Object? value) {
  if (value is! Map || value.isEmpty || value.length > 64)
    block('Invalid operator policy entries');
  return value;
}

FunctionRequirements _function(Object? value) {
  final spec = fields(value, {
    'runtime',
    'deployment',
    'execute',
    'events',
    'scopes',
  });
  return (
    runtime: _id(spec['runtime']),
    deployment: _id(spec['deployment']),
    execute: _strings(spec['execute']),
    events: _strings(spec['events']),
    scopes: _strings(spec['scopes']),
  );
}

FixtureReadPolicy _fixtureRead(Object? value, DatabaseRequirements? database) {
  final spec = fields(value, {'tenant', 'tables'});
  final tables = <String, FixtureTableRead>{};
  for (final entry in _entries(spec['tables']).entries) {
    final table = _id(entry.key);
    if (database == null ||
        !database.tableGrants.containsKey(table) ||
        tables.length >= 16) {
      block('Fixture inventory requires reviewed database tables');
    }
    final shape = fields(entry.value, {
      'runField',
      'ownerField',
      'tenantField',
      'permissions',
    });
    final run = _id(shape['runField']);
    final owner = _id(shape['ownerField']);
    final tenant = _id(shape['tenantField']);
    if ({run, owner, tenant}.length != 3)
      block('Ambiguous fixture scope fields');
    tables[table] = (
      runField: run,
      ownerField: owner,
      tenantField: tenant,
      permissions: _strings(shape['permissions']),
    );
  }
  return (tenant: _id(spec['tenant']), tables: tables);
}

Map<String, OperatorGrant> parseOperatorPolicy(String text) {
  Object? yaml;
  try {
    yaml = loadYaml(text);
  } catch (_) {
    block('Invalid operator policy YAML');
  }
  final policy = fields(yaml, {'version', 'targets'});
  if (policy['version'] is! int || policy['version'] != 1)
    block('Expected operator policy version 1');
  final grants = <String, OperatorGrant>{};
  for (final entry in _entries(policy['targets']).entries) {
    final project = _id(entry.key);
    final spec = fields(entry.value, {
      'endpoint',
      'organization',
      'operatorActor',
      'operations',
      'fixtureRead',
      'database',
      'functions',
    });
    final endpoint = dedicatedEndpoint(spec['endpoint']);
    final organization = _id(spec['organization']);
    final operations = _strings(spec['operations']);
    if (operations.isEmpty ||
        !const {
          'identity',
          'preflight',
          'fixture-read',
          'fixtures',
          'schema-apply',
        }.containsAll(operations)) {
      block('Unsupported operator permission');
    }
    DatabaseRequirements? database;
    if (spec.containsKey('database')) {
      final db = fields(spec['database'], {'id', 'tables'});
      database = (
        id: _id(db['id']),
        tableGrants: {
          if (db.containsKey('tables'))
            for (final t in _entries(db['tables']).entries)
              _id(t.key): _strings(t.value),
        },
      );
    }
    final functions = <String, FunctionRequirements>{
      if (spec.containsKey('functions'))
        for (final f in _entries(spec['functions']).entries)
          _id(f.key): _function(f.value),
    };
    if (!operations.contains('preflight') &&
        (database != null || functions.isNotEmpty)) {
      block('Resource requirements need preflight permission');
    }
    final pin = adapterTarget(project);
    if (pin != null &&
        (endpoint != cliEndpoint || organization != pin.organization)) {
      block('Operator policy conflicts with reviewed adapter');
    }
    if (operations.contains('fixtures') && pin?.hasFixtureAdapter != true ||
        operations.contains('schema-apply') && pin?.catalog == null) {
      block('No approved adapter for operator permission');
    }
    if (pin?.hasFixtureAdapter == true &&
        (database != null || functions.isNotEmpty)) {
      block('Cannot replace pinned fixture requirements');
    }
    final target = pin?.hasFixtureAdapter == true
        ? pin!
        : ReviewedTarget(
            project,
            organization,
            database: database,
            functions: functions,
            catalog: pin?.catalog,
          );
    if (operations.contains('fixture-read') !=
            spec.containsKey('fixtureRead') ||
        operations.contains('fixture-read') &&
            !operations.contains('preflight')) {
      block('Fixture reads require preflight and an explicit scope');
    }
    grants[project] = (
      operatorActor: spec.containsKey('operatorActor')
          ? _id(spec['operatorActor'])
          : null,
      fixtureRead: operations.contains('fixture-read')
          ? _fixtureRead(spec['fixtureRead'], target.database)
          : null,
      endpoint: endpoint,
      target: target,
      operations: operations,
    );
  }
  return grants;
}
