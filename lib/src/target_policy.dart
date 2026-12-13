import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:yaml/yaml.dart';
import 'config.dart';

const policyPath = '/etc/appweval/targets.yaml';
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
// Local Docker image ID (linux/amd64), not a mutable runtime tag.
const todoFunctionImage =
    '4702df37a82c41cc17307037c3957f0bc406bd3820c1a5eb0ca812978b6848e3';

// The operator controls /etc. No alternate path from a worktree, flag or HOME.
void requireProtectedFile(String file) {
  if (!file.startsWith('/')) block('Expected absolute operator path');
  final paths = <String>[file];
  for (
    var parent = File(file).parent;
    parent.path != '/';
    parent = parent.parent
  ) {
    paths.add(parent.path);
  }
  for (final path in paths.reversed) {
    final info = FileStat.statSync(path);
    final expected = path == file
        ? FileSystemEntityType.file
        : FileSystemEntityType.directory;
    if (FileSystemEntity.isLinkSync(path) ||
        info.type != expected ||
        (info.mode & 0x12) != 0) {
      block('Machine policy missing or unsafe');
    }
    final owner = Process.runSync('/usr/bin/stat', [
      '-c',
      '%u',
      path,
    ], includeParentEnvironment: false);
    if (owner.exitCode != 0 || owner.stdout != '0\n') {
      block('Machine policy must be root-owned');
    }
  }
}

String _machinePolicyText() {
  requireProtectedFile(policyPath);
  return readSmall(policyPath);
}

TargetPolicy machinePolicy(String alias) =>
    TargetPolicy.parse(_machinePolicyText(), alias);

// Configuration only. Read one protected snapshot for both pilots; a change
// between two independent reads must not mask a shared project.
void checkMachineFixtures() =>
    checkPilotPolicies(_machinePolicyText(), DateTime.now().toUtc());

// The Todo project is deliberately independent of both active pilots. Its
// tenant is the console organization; the actor is the evaluator, not a guest.
({String host, String digest}) checkMachineTodo() {
  final text = _machinePolicyText();
  final host = checkTodoPolicy(text, DateTime.now().toUtc());
  return (host: host, digest: sha256.convert(utf8.encode(text)).toString());
}

String checkTodoPolicy(String text, DateTime now) {
  final policy = TargetPolicy.parse(text, 'appweval-todo');
  policy.checkExpiry(now);
  final endpoint = policy._identity['endpoint']!;
  final host = Uri.parse(endpoint).host;
  final labels = host.split('.');
  final label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  if (endpoint != 'https://$host/v1' ||
      host.length > 253 ||
      labels.length < 2 ||
      labels.any((part) => !label.hasMatch(part)) ||
      !RegExp(r'^[a-z]{2,63}$').hasMatch(labels.last) ||
      labels.last == 'localhost') {
    block('Todo requires a canonical DNS name on HTTPS port 443');
  }
  const expected = {
    'project': 'appweval-todo',
    'database': 'todo',
    'tenant': '6b1d10420007fd2720f0',
  };
  if (expected.entries.any((e) => policy._identity[e.key] != e.value)) {
    block('Todo target does not match the dedicated project');
  }
  if (!policy._operations.containsAll(fixtureOperations)) {
    block('Todo requires read, fixture.create and fixture.delete');
  }
  if (policy._runtimes['function'] != todoFunctionImage) {
    block('Todo function image does not match the reviewed runtime');
  }
  return host;
}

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
