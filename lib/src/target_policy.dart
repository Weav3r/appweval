import 'dart:io';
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
const allowedOperations = {'read', 'fixture.create', 'fixture.delete'};

// The operator controls /etc. No alternate path from a worktree, flag or HOME.
TargetPolicy machinePolicy(String alias) {
  for (final path in ['/etc', '/etc/appweval', policyPath]) {
    final info = FileStat.statSync(path);
    final expected = path == policyPath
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
  return TargetPolicy.parse(readSmall(policyPath), alias);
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

  static TargetPolicy parse(String text, String alias) {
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
    TargetPolicy? selected;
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
          ops.any((op) => !allowedOperations.contains(op))) {
        block('Unsupported or missing policy operations');
      }
      final expiry = target['expires'];
      final expires = expiry is String ? DateTime.tryParse(expiry) : null;
      if (expires == null ||
          !expires.isUtc ||
          expires.toIso8601String() != expiry) {
        block('Expected canonical UTC expiry');
      }
      if (name == alias) {
        selected = TargetPolicy._(
          identity,
          ids,
          ops.cast<String>().toSet(),
          expires,
        );
      }
    }
    return selected ?? block('Target not allowlisted');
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
