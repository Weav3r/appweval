import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'config.dart';
import 'evidence.dart';
import 'target_policy.dart';
import 'operator_policy.dart';
import 'schema_plan.dart';
import 'appwlocal.dart' show RunnerFault;
part 'schema_apply.dart';

part 'cli_fixture.dart';
part 'fixture_resources.dart';
part 'fixture_receipt.dart';
part 'operator.dart';

// No paths, record IDs or targets are accepted from a fixture manifest. The
// synthetic store and its allocation journal commit together on each step.
const _actions = {
  'preflight',
  'cycle',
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
  // Applying cleanup must verify absence before reporting success.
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

  static List<String> pending() => _pending('fixtures', _read);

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
        (state['phase'] == 'ready' && rows.length != _order.length) ||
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

  static SyntheticFixture _open(
    String id,
    File file,
    bool create,
    void Function()? afterCommit,
  ) {
    final fixture = SyntheticFixture._(id, file, afterCommit);
    if (create) {
      fixture._save();
    } else {
      final state = _read(file, id);
      fixture._phase = state['phase'];
      fixture._jobs = state['jobs'];
      for (final row in state['rows']) {
        fixture._rows[row['kind']] = row;
      }
    }
    return fixture;
  }

  void _save() {
    final data = {
      'version': 1,
      'id': id,
      'phase': _phase,
      'jobs': _jobs,
      'rows': _rows.values.toList(),
    };
    _commit(_file, id, data);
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
    _prerequisites();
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

String _store(String key) =>
    privateState(key, [Directory.current.resolveSymbolicLinksSync()]);

List<String> _pending(String store, Map Function(File, String) read) {
  final result = <String>[];
  for (final entry in Directory(_store(store)).listSync(followLinks: false)) {
    final name = entry.path.split('/').last;
    if (!name.endsWith('.json')) continue;
    final id = name.substring(0, name.length - 5);
    if (!_handle.hasMatch(id)) continue;
    try {
      if (entry is File && read(entry, id)['phase'] == 'clean') continue;
    } on FormatException {
      /* Uncertain ownership must remain discoverable. */
    }
    result.add(id);
  }
  return result..sort();
}

// The lock covers validation through the final read-back, even on a retry.
void _withRun(
  String id,
  void Function(FixtureAdapter) use, {
  required bool create,
  void Function()? afterCommit,
  FixtureCli? cli,
  String? operatorId,
  FixtureResources? resources,
}) {
  if (!_handle.hasMatch(id)) block('Invalid fixture handle');
  final base = _store(
    resources != null
        ? _ResourceFixture.store
        : cli == null
        ? 'fixtures'
        : _cliStore(operatorId),
  );
  final file = File(local(base, '$id.json'));
  if (!create && !file.existsSync()) block('Unknown fixture handle');
  final lock = File(local(base, '$id.lock')).openSync(mode: FileMode.append);
  try {
    try {
      lock.lockSync();
    } on FileSystemException {
      block('Fixture operation in progress');
    }
    if (create && file.existsSync()) block('Fixture handle already allocated');
    use(
      resources != null
          ? _ResourceFixture(id, file, resources, create)
          : cli == null
          ? SyntheticFixture._open(id, file, create, afterCommit)
          : _CliFixture(id, file, cli, create, operatorId),
    );
  } finally {
    lock.closeSync();
  }
}

void _commit(File file, String id, Map data) {
  // Only the renamed snapshot counts. Never follow a stale staging link.
  final staging = File(local(file.parent.path, '$id.tmp'));
  if (staging.existsSync()) staging.deleteSync();
  staging.createSync(exclusive: true);
  staging.writeAsStringSync(jsonEncode(data), flush: true);
  staging.renameSync(file.path);
}

void fixtureCommand(
  List<String> args,
  Map<String, Object> report, {
  void Function()? afterCommit,
  FixtureCli? cli,
  String? operatorId,
  FixtureResources? resources,
}) {
  if (resources != null && (operatorId != null || cli != null)) {
    block('Ambiguous fixture adapter');
  }
  final cleanup = args.first == 'cleanup';
  final action = cleanup ? 'cleanup' : args.elementAtOrNull(1);
  if (!cleanup && !_actions.contains(action))
    block(
      'Expected fixture preflight, plan, cycle, prepare, describe, verify, pending or verify-clean',
    );
  String? handle, configPath;
  final flags = <String>{};
  for (var i = cleanup ? 1 : 2; i < args.length; i++) {
    final arg = args[i];
    if (action == 'preflight' &&
        arg == '--appwrite-config' &&
        configPath == null &&
        ++i < args.length) {
      configPath = args[i];
    } else if (arg == '--run' && handle == null && ++i < args.length) {
      handle = args[i];
    } else if (!(arg == '--json' ||
            action == 'preflight' && arg == '--todo' ||
            cleanup && ['--apply', '--dry-run'].contains(arg)) ||
        !flags.add(arg)) {
      block('Invalid fixture options');
    }
  }
  if (cleanup && flags.contains('--apply') == flags.contains('--dry-run'))
    block('Specify either --dry-run or --apply');
  if (action == 'preflight') {
    if (handle != null) block('Unexpected fixture handle');
    if (resources != null) {
      if (flags.contains('--todo') || configPath != null)
        block('Unexpected resource target');
      resources.checkContext();
      resources.checkWorkerIdle();
      report['profile'] = 'offline-appwrite-cli';
      return;
    }
    if (cli != null) {
      if (flags.contains('--todo') || configPath != null)
        block('Unexpected sandbox target');
      if (operatorId == null) report['profile'] = 'offline-appwrite-cli';
      _CliFixture.checkContext(cli, operatorId);
      report['identity'] = operatorId == null
          ? 'verified test peer'
          : 'verified operator';
      return;
    }
    final todo = flags.contains('--todo');
    report.addAll({
      'scope': todo ? 'todo-policy-only' : 'pilot-policy-only',
      if (!todo) 'pilots': pilotAliases.toList(),
      'runtimeProof': 'not verified',
      'policy': 'blocked',
    });
    if (!todo) block('No approved default fixture target');
    checkProjectLink(
      Directory.current.resolveSymbolicLinksSync(),
      taskBoardTarget.project,
      configPath: configPath,
    );
    report['policy'] = 'valid configuration only';
    return;
  }
  if (operatorId == null) {
    report['profile'] = cli == null && resources == null
        ? 'synthetic-fixtures'
        : 'offline-appwrite-cli';
  }
  if (action == 'plan' || action == 'pending') {
    if (handle != null) block('Unexpected fixture handle');
    if (resources != null) {
      if (action == 'plan') {
        report.addAll(_ResourceFixture.blueprint);
      } else {
        report['pending'] = _pending(
          _ResourceFixture.store,
          _ResourceFixture.read,
        );
      }
    } else if (action == 'plan') {
      report.addAll(
        cli == null ? SyntheticFixture.blueprint : _CliFixture.blueprint,
      );
    } else {
      report['pending'] = cli == null
          ? SyntheticFixture.pending()
          : _pending(_cliStore(operatorId), _CliFixture.read);
    }
    return;
  }
  final cycle = action == 'cycle';
  if (cycle && handle != null) block('A cycle requires a fresh handle');
  final create = cycle || action == 'prepare' && handle == null;
  if (create) handle = _newHandle();
  if (handle == null || !_handle.hasMatch(handle))
    block('Expected --run fx-<32 hex digits>');
  report['fixture'] = handle;
  var requiredCleanup = action == 'verify-clean' || flags.contains('--apply');
  if (cleanup) report['dryRun'] = !requiredCleanup;
  try {
    _withRun(
      handle,
      (fixture) {
        try {
          switch (action) {
            case 'cycle':
              // Adapters verify before prepare returns. A failed read
              // after confirmed creation still requires scoped retirement.
              report['verification'] = 'failed';
              try {
                fixture.prepare();
                report['verification'] = 'passed';
              } finally {
                final phase = fixture.describe()['phase'];
                if (phase == 'ready') {
                  requiredCleanup = true;
                  fixture.cleanup(dryRun: true);
                  final preview = fixture.describe();
                  report['cleanupPreview'] = preview['cleanupOrder']!;
                  fixture.cleanup(dryRun: false);
                  report['cleanup'] = 'verified';
                  requiredCleanup = false;
                } else {
                  // A context refusal before intent has nothing to retire.
                  requiredCleanup = switch (fixture) {
                    _CliFixture f => f.file.existsSync(),
                    _ResourceFixture f => f.file.existsSync(),
                    _ => true,
                  };
                }
              }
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
      cli: cli,
      operatorId: operatorId,
      resources: resources,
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
