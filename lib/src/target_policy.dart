import 'dart:convert';
import 'package:yaml/yaml.dart';
import 'config.dart';

const participants = {'client', 'database', 'function', 'worker'};
const identityKeys = {
  'environment',
  'endpoint',
  'project',
  'database',
  'tenant',
  'actor',
};
const fixtureOperations = {'read', 'fixture.create', 'fixture.delete'};
const pilotAliases = {'school-report', 'rfg'};

// The trusted toolkit selects both the file and the allowed destination.
// Candidate settings cannot add projects or authorize a live operation.
const cliEndpoint = 'https://appw.appexpanse.space/v1';
const developmentOrganizations = {
  'appweval-todo': '6b1d10420007fd2720f0',
  'rfg-dev': '64616caf7299e0788105', // Identity reads only.
  'appweval-rfg': '6b1d10420007fd2720f0',
};
const _links = {
  'appweval-todo': (
    path: 'examples/task_board/appwrite.config.json',
    endpoint: cliEndpoint,
  ),
};

void checkProjectLink(String root, String project, {String? configPath}) {
  final link = _links[project] ?? block('Test project not allowlisted');
  ProjectLink.validate(root, configPath ?? link.path, project, link.endpoint);
}

// A read-only selection. This validates resource references, never executes
// commands or follows function source paths inside the resource arrays.
class ProjectLink {
  final String _root;
  final String _base;
  final Map<String, String> _files = {};
  String get path => local(_root, _base);

  static const _resources = {
    'functions',
    'sites',
    'databases',
    'tablesDB',
    'tables',
    'topics',
    'teams',
    'buckets',
    'webhooks',
    'messages',
  };

  static String _jsonPath(Object? input) {
    final path = relative(
      input is String && input.startsWith('./') ? input.substring(2) : input,
    );
    if (!path.endsWith('.json') || path.split('/').last == 'appwrite.json') {
      block('Expected a local, non-legacy Appwrite JSON file');
    }
    return path;
  }

  Object? _load(String name) {
    if (_files.containsKey(name)) block('Repeated Appwrite config reference');
    final text = readSmall(local(_root, name), limit: 1048576);
    _files[name] = text;
    try {
      return jsonDecode(text);
    } on FormatException {
      block('Invalid Appwrite configuration JSON');
    }
  }

  ProjectLink.validate(this._root, String base, String project, String endpoint)
    : _base = _jsonPath(base) {
    final config = _load(_base);
    if (config is! Map ||
        config['projectId'] != project ||
        config['endpoint'] != endpoint ||
        config.containsKey('environmentId')) {
      block('Appwrite project or endpoint does not match the allowlist');
    }
    if (!config.containsKey('includes')) return;
    final includes = fields(config['includes'], _resources);
    final parent = _base.substring(0, _base.lastIndexOf('/') + 1);
    for (final entry in includes.entries) {
      if (config.containsKey(entry.key)) block('Ambiguous Appwrite resource');
      final rows = _load('$parent${_jsonPath(entry.value)}');
      if (rows is! List || rows.any((item) => item is! Map)) {
        block('Expected an Appwrite resource array');
      }
    }
  }

  List<String> arguments(List<String> command) {
    for (final entry in _files.entries) {
      if (readSmall(local(_root, entry.key), limit: 1048576) != entry.value) {
        block('Appwrite configuration changed');
      }
    }
    return [...command, '--config-file', path];
  }
}

// Pure synthetic policy comparisons below are not operator configuration.

void checkPilotPolicies(String text, DateTime now) {
  final policies = TargetPolicy._parseAll(text);
  final projects = <String>{};
  for (final alias in pilotAliases) {
    final policy = policies[alias] ?? block('Missing $alias policy');
    if (!now.isBefore(policy._expires)) block('Expired $alias policy');
    if (!policy._operations.containsAll(fixtureOperations)) {
      block('$alias requires read, fixture.create and fixture.delete');
    }
    if (!projects.add(policy._identity['project']!)) {
      block('Pilot fixtures require distinct project IDs');
    }
  }
}

String _id(Object? value) {
  if (value is! String ||
      !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$').hasMatch(value)) {
    block('Invalid policy identifier');
  }
  return value;
}

// An independently obtained observation, never accepted from the CLI or YAML.
typedef Observation = ({
  Map<String, String> identity,
  String runtime,
  DateTime observedAt,
});

class TargetPolicy {
  final Map<String, String> _identity;
  final Map<String, String> _runtimes;
  final Set<String> _operations;
  final DateTime _expires;
  TargetPolicy._(
    this._identity,
    this._runtimes,
    this._operations,
    this._expires,
  );

  static TargetPolicy parse(String text, String alias) =>
      _parseAll(text)[alias] ?? block('Target not allowlisted');

  static Map<String, TargetPolicy> _parseAll(String text) {
    Object? raw;
    try {
      raw = loadYaml(text);
    } catch (_) {
      block('Invalid policy YAML');
    }
    final doc = fields(raw, {'version', 'targets'});
    final targets = doc['targets'];
    if (doc['version'] is! int ||
        doc['version'] != 1 ||
        targets is! Map ||
        targets.isEmpty) {
      block('Expected version 1 with an explicit target allowlist');
    }
    final seen = <String>{};
    final policies = <String, TargetPolicy>{};
    for (final entry in targets.entries) {
      final name = _id(entry.key);
      final target = fields(entry.value, {
        ...identityKeys,
        'runtimes',
        'operations',
        'expires',
      });
      final endpoint = target['endpoint'];
      final uri = endpoint is String ? Uri.tryParse(endpoint) : null;
      if (target['environment'] != 'dedicated-test' ||
          uri == null ||
          uri.scheme != 'https' ||
          uri.host.isEmpty ||
          uri.port < 1 ||
          uri.port > 65535 ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment ||
          uri.path != '/v1' ||
          uri.toString() != endpoint ||
          !RegExp(
            r'^https://[a-z0-9.-]+(:[0-9]+)?/v1$',
          ).hasMatch(endpoint as String)) {
        block('Expected an exact dedicated test endpoint');
      }
      final identity = {
        for (final k in identityKeys)
          k: k == 'endpoint' ? endpoint : _id(target[k]),
      };
      if (!seen.add('$endpoint/${identity['project']}')) {
        block('Ambiguous target policy');
      }
      final runtimes = fields(target['runtimes'], participants);
      final ids = {for (final role in participants) role: _id(runtimes[role])};
      final ops = target['operations'];
      if (ops is! List ||
          ops.isEmpty ||
          ops.any((op) => !fixtureOperations.contains(op))) {
        block('Unsupported or missing policy operations');
      }
      final expiry = target['expires'];
      final expires = expiry is String ? DateTime.tryParse(expiry) : null;
      if (expires == null ||
          !expires.isUtc ||
          expires.toIso8601String() != expiry) {
        block('Expected canonical UTC expiry');
      }
      policies[name] = TargetPolicy._(
        identity,
        ids,
        ops.cast<String>().toSet(),
        expires,
      );
    }
    return policies;
  }

  void checkExpiry(DateTime now) {
    if (!now.isBefore(_expires)) block('Expired target policy');
  }

  // Pure comparison only. No network, callbacks, tokens or live authorization.
  void verify(
    String operation,
    Map<String, Observation> observations,
    DateTime now,
  ) {
    checkExpiry(now);
    // Do not start a fixture we cannot inspect and retire. Keep cleanup
    // possible under a narrower read + delete recovery policy.
    if (operation == 'fixture.delete' && !_operations.contains('read')) {
      block('Fixture cleanup requires verification permission');
    }
    if (operation == 'fixture.create' &&
        !_operations.containsAll(fixtureOperations)) {
      block('Fixture creation requires verification and cleanup permissions');
    }
    if (!_operations.contains(operation) ||
        observations.length != participants.length) {
      block('Unapproved operation or incomplete proof');
    }
    for (final role in participants) {
      final proof = observations[role];
      if (proof == null ||
          proof.runtime != _runtimes[role] ||
          proof.observedAt.isAfter(now) ||
          now.difference(proof.observedAt) >= const Duration(minutes: 2) ||
          proof.identity.length != _identity.length ||
          _identity.keys.any((k) => proof.identity[k] != _identity[k])) {
        block('Missing, stale or conflicting target identity');
      }
    }
  }
}
