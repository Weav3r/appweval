import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'config.dart';
import 'evidence.dart';
import 'target_policy.dart';
import 'todo_host.dart';

// No paths, record IDs or targets are accepted from a fixture manifest. The
// synthetic store and its allocation journal commit together on each step.
const _actions = {
  'preflight',
  'plan',
  'prepare',
  'describe',
  'verify',
  'verify-clean',
  'pending',
};
final _handle = RegExp(r'^fx-[a-f0-9]{32}$');
const _policy = {'role': 'member', 'access': 'own-tenant'};
const _order = ['marker', 'actor', 'membership', 'task', 'receipt'];

abstract interface class FixtureAdapter {
  Map<String, Object> plan();
  void prepare();
  void verify();
  Map<String, Object> describe();
  void cleanup({required bool dryRun});
  void verifyClean();
}

String _newHandle() {
  final random = Random.secure();
  return 'fx-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}

class SyntheticFixture implements FixtureAdapter {
  final String id;
  final File _file;
  final void Function()? _afterCommit;
  String _phase = 'preparing';
  int _jobs = 0;
  final _rows = <String, Map>{};
  SyntheticFixture._(this.id, this._file, this._afterCommit);

  static Map<String, Object> get blueprint => {
    'owned': _order,
    'borrowed': ['policy'],
    'cleanupOrder': _order.reversed.toList(),
  };
  @override
  Map<String, Object> plan() => blueprint;

  static String get _directory =>
      privateState('fixtures', [Directory.current.resolveSymbolicLinksSync()]);

  static List<String> pending() {
    final result = <String>[];
    for (final entry in Directory(_directory).listSync(followLinks: false)) {
      final name = entry.path.split('/').last;
      if (!name.endsWith('.json')) continue;
      final id = name.substring(0, name.length - 5);
      if (!_handle.hasMatch(id)) continue;
      try {
        if (entry is File && _read(entry, id)['phase'] == 'clean') continue;
      } on FormatException {
        /* Uncertain ownership must remain discoverable. */
      }
      result.add(id);
    }
    return result..sort();
  }

  static Map _read(File file, String id) {
    final state = fields(jsonDecode(readSmall(file.path)), {
      'version',
      'id',
      'phase',
      'jobs',
      'rows',
    });
    final jobs = state['jobs'];
    final rows = state['rows'];
    if (state['version'] != 1 ||
        state['id'] != id ||
        !['preparing', 'ready', 'cleaning', 'clean'].contains(state['phase']) ||
        jobs is! int ||
        jobs < 0 ||
        rows is! List ||
        rows.length > _order.length ||
        (state['phase'] == 'clean' && (rows.isNotEmpty || jobs != 0)))
      block('Invalid fixture journal');
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      if (row is! Map ||
          row['kind'] != _order[i] ||
          row['owner'] != id ||
          row['tenant'] != 'tenant-$id' ||
          row['ownership'] != 'owned')
        block('Uncertain fixture ownership');
    }
    return state;
  }

  // The lock covers validation through the final read-back, even on a retry.
  static void _withRun(
    String id,
    void Function(FixtureAdapter) use, {
    bool create = false,
    void Function()? afterCommit,
  }) {
    if (!_handle.hasMatch(id)) block('Invalid fixture handle');
    final base = _directory;
    final file = File(local(base, '$id.json'));
    if (!create && !file.existsSync()) block('Unknown fixture handle');
    final lock = File(local(base, '$id.lock')).openSync(mode: FileMode.append);
    try {
      try {
        lock.lockSync();
      } on FileSystemException {
        block('Fixture operation in progress');
      }
      final fixture = SyntheticFixture._(id, file, afterCommit);
      if (create) {
        if (file.existsSync()) block('Fixture handle already allocated');
        fixture._save();
      } else {
        final state = _read(file, id);
        fixture._phase = state['phase'];
        fixture._jobs = state['jobs'];
        for (final row in state['rows']) {
          fixture._rows[row['kind']] = row;
        }
      }
      use(fixture);
    } finally {
      lock.closeSync();
    }
  }

  void _save() {
    final data = {
      'version': 1,
      'id': id,
      'phase': _phase,
      'jobs': _jobs,
      'rows': _rows.values.toList(),
    };
    // Only the renamed snapshot counts. Replace a partial staging file left by
    // a killed writer without opening it for writing or following links.
    final staging = File(local(_file.parent.path, '$id.tmp'));
    if (staging.existsSync()) staging.deleteSync();
    staging.createSync(exclusive: true);
    staging.writeAsStringSync(jsonEncode(data), flush: true);
    staging.renameSync(_file.path);
    _afterCommit?.call();
  }

  Map _expected(String kind) => {
    'kind': kind,
    'owner': id,
    'tenant': 'tenant-$id',
    'ownership': 'owned',
    ...switch (kind) {
      'actor' => {'role': _policy['role']},
      'membership' => {
        'actor': 'actor-$id',
        'active': true,
        'access': _policy['access'],
      },
      'task' => {'actor': 'actor-$id', 'complete': true},
      'receipt' => {'task': 'task-$id', 'count': 1},
      _ => const <String, Object>{},
    },
  };

  void _prerequisites() {
    if (_jobs != 0) block('Fixture jobs outstanding');
    for (final entry in _rows.entries) {
      final expected = _expected(entry.key);
      if (entry.value.length != expected.length ||
          expected.entries.any((e) => entry.value[e.key] != e.value))
        block('Invalid fixture prerequisites');
    }
  }

  @override
  void prepare() {
    if (_phase == 'ready') return verify();
    if (_phase != 'preparing') block('Retired fixtures cannot be reused');
    _prerequisites();
    for (final kind in _order.skip(_rows.length)) {
      _rows[kind] = _expected(kind);
      _save();
    }
    _phase = 'ready';
    _save();
    verify();
  }

  @override
  void verify() {
    if (_phase != 'ready' || _rows.length != _order.length)
      block('Fixture not ready');
    _prerequisites();
  }

  @override
  Map<String, Object> describe() => {
    'phase': _phase,
    'remaining': _rows.length,
    'jobs': _jobs,
    'cleanupOrder': _rows.keys.toList().reversed.toList(),
  };

  @override
  void cleanup({required bool dryRun}) {
    if (_jobs != 0) block('Fixture jobs outstanding');
    if (dryRun) return;
    if (_phase != 'clean') {
      // Fence preparation before removing the first dependent. This adapter
      // has a fixed, bounded set, so no remote collection scan is needed.
      _phase = 'cleaning';
      _save();
      while (_rows.isNotEmpty) {
        _rows.remove(_rows.keys.last);
        _save();
      }
      _phase = 'clean';
      _save();
    }
    verifyClean();
  }

  @override
  void verifyClean() {
    if (_read(_file, id)['phase'] != 'clean')
      block('Fixture cleanup incomplete');
  }
}

void fixtureCommand(
  List<String> args,
  Map<String, Object> report, {
  void Function()? afterCommit,
}) {
  final cleanup = args.first == 'cleanup';
  final action = cleanup ? 'cleanup' : args.elementAtOrNull(1);
  if (!cleanup && !_actions.contains(action))
    block(
      'Expected fixture preflight, plan, prepare, describe, verify, pending or verify-clean',
    );
  String? handle;
  final flags = <String>{};
  for (var i = cleanup ? 1 : 2; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--run' && handle == null && ++i < args.length) {
      handle = args[i];
    } else if (!(arg == '--json' ||
            action == 'preflight' && ['--todo', '--host'].contains(arg) ||
            cleanup && ['--apply', '--dry-run'].contains(arg)) ||
        !flags.add(arg)) {
      block('Invalid fixture options');
    }
  }
  if (cleanup && flags.contains('--apply') == flags.contains('--dry-run'))
    block('Specify either --dry-run or --apply');
  if (action == 'preflight') {
    if (handle != null) block('Unexpected fixture handle');
    final todo = flags.contains('--todo');
    if (flags.contains('--host')) {
      if (!todo) block('--host requires --todo');
      report.addAll({
        'scope': 'todo-host-static-only',
        'runtimeProof': 'not verified',
        'host': 'blocked',
      });
      checkTodoHost(report);
      report['host'] = 'valid static configuration only';
      return;
    }
    report.addAll({
      'scope': todo ? 'todo-policy-only' : 'pilot-policy-only',
      if (!todo) 'pilots': pilotAliases.toList(),
      'runtimeProof': 'not verified',
      'policy': 'blocked',
    });
    if (todo) {
      checkMachineTodo();
    } else {
      checkMachineFixtures();
    }
    report['policy'] = 'valid configuration only';
    return;
  }
  report['profile'] = 'synthetic-fixtures';
  if (action == 'plan' || action == 'pending') {
    if (handle != null) block('Unexpected fixture handle');
    if (action == 'plan') {
      report.addAll(SyntheticFixture.blueprint);
    } else {
      report['pending'] = SyntheticFixture.pending();
    }
    return;
  }
  final create = action == 'prepare' && handle == null;
  if (create) handle = _newHandle();
  if (handle == null || !_handle.hasMatch(handle))
    block('Expected --run fx-<32 hex digits>');
  report['fixture'] = handle;
  final requiredCleanup = action == 'verify-clean' || flags.contains('--apply');
  if (cleanup) report['dryRun'] = !requiredCleanup;
  try {
    SyntheticFixture._withRun(
      handle,
      (fixture) {
        try {
          switch (action) {
            case 'prepare':
              fixture.prepare();
            case 'verify':
              fixture.verify();
            case 'cleanup':
              fixture.cleanup(dryRun: !requiredCleanup);
            case 'verify-clean':
              fixture.verifyClean();
          }
        } finally {
          report.addAll(fixture.describe());
        }
      },
      create: create,
      afterCommit: afterCommit,
    );
    if (requiredCleanup) report['cleanup'] = 'verified';
  } on FormatException {
    if (!requiredCleanup) rethrow;
    report.addAll({
      'cleanup': 'unresolved',
      'reason': 'Cleanup unverified; inspect the fixture before retrying',
    });
    exitCode = 3;
  } on FileSystemException {
    // An in-memory mutation may have failed to commit. Do not report it as
    // persisted or claim there are no remaining records.
    for (final key in ['phase', 'remaining', 'jobs', 'cleanupOrder']) {
      report.remove(key);
    }
    if (requiredCleanup) report['cleanup'] = 'unresolved';
    report['reason'] = 'Fixture storage unavailable';
    exitCode = 3;
  }
}
