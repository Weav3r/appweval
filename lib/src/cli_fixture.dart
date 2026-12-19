part of 'fixtures.dart';

// Only the isolated harness and the explicit operator command supply a runner.
typedef FixtureCli = ({int exit, String output}) Function(List<String> args);

// A bounded CLI contract: one incomplete task, no event workers or receipts.
// Reuse the fixture command parser, lock, journal commits and failure reporting.
class _CliFixture implements FixtureAdapter {
  static const store = 'offline-cli-fixtures';

  final String? operatorId;
  void _checkContext() => checkContext(cli, operatorId);

  static void checkContext(FixtureCli cli, [String? operatorId]) {
    final live = operatorId != null;
    Map inspect(List<String> args) {
      final result = cli([...args, '--raw']);
      if (result.exit != 0 || result.output.length > 65536) {
        block('CLI identity unavailable; check the isolated appwrite login');
      }
      final value = jsonDecode(result.output);
      if (value is! Map) block('Malformed CLI identity');
      return value;
    }

    if (inspect(['whoami'])['Endpoint'] !=
        (live ? todoEndpoint : 'http://127.0.0.1:32721/v1')) {
      block('Unexpected CLI endpoint');
    }
    final account = inspect(['account', 'get']);
    if (account[r'$id'] != (operatorId ?? 'fixture-operator') ||
        account['status'] != true) {
      block('Unexpected CLI endpoint or actor');
    }
    final project = inspect(['project', 'get']);
    if (project[r'$id'] != (live ? 'appweval-todo' : 'fixture-test') ||
        project['teamId'] != (live ? '6b1d10420007fd2720f0' : 'fixture-org')) {
      block('Unexpected CLI project or organization');
    }
    final worker = inspect([
      'functions',
      'get',
      '--function-id',
      'todo-completion',
    ]);
    final events = worker['events'],
        scopes = worker['scopes'],
        execute = worker['execute'];
    if (worker[r'$id'] != 'todo-completion' ||
        worker['enabled'] != true ||
        worker['runtime'] != 'dart-3.5' ||
        worker['deploymentId'] != '6b1eab29d591c2a43238' ||
        execute is! List ||
        execute.isNotEmpty ||
        events is! List ||
        events.length != 1 ||
        events.single !=
            'databases.todo.collections.tasks.documents.*.update' ||
        scopes is! List ||
        scopes.length != 2 ||
        !scopes.contains('rows.read') ||
        !scopes.contains('rows.write')) {
      block('Unexpected Todo completion worker');
    }
    final database = inspect(['tablesdb', 'get', '--database-id', 'todo']);
    if (database[r'$id'] != 'todo' || database['enabled'] != true) {
      block('Unexpected CLI database');
    }
    for (final table in ['tasks', 'completion_receipts']) {
      final meta = inspect([
        'tablesdb',
        'get-table',
        '--database-id',
        'todo',
        '--table-id',
        table,
      ]);
      final grants = meta[r'$permissions'];
      if (meta[r'$id'] != table ||
          meta['databaseId'] != 'todo' ||
          meta['enabled'] != true ||
          meta['rowSecurity'] != true ||
          grants is! List ||
          (table == 'tasks'
              ? grants.length != 1 || grants.single != 'create("users")'
              : grants.isNotEmpty)) {
        block('Unexpected CLI table or access policy');
      }
    }
  }

  static const blueprint = {
    'owned': ['task'],
    'borrowed': <String>[],
    'cleanupOrder': ['task'],
  };
  final String id;
  final File file;
  final FixtureCli cli;
  String phase = 'allocating';
  bool? deleteAcknowledged;
  // CLI 28.19 expects a decimal string, not the Dart SDK model's int.
  static final _sequence = RegExp(r'^[1-9][0-9]{0,19}$');
  String? sequence;
  String get rowId => id.substring(3);
  late final String owner;
  String? createdAt, updatedAt;
  List<String> get permissions => [
    for (final op in ['read', 'update', 'delete']) '$op("user:$owner")',
  ];
  Map<String, Object> get data => {
    'runId': id,
    'ownerId': owner,
    'title': 'Fixture',
    'done': false,
  };

  _CliFixture(this.id, this.file, this.cli, bool create, this.operatorId) {
    if (create) {
      owner = _newHandle();
    } else {
      final saved = read(file, id);
      owner = saved['owner'];
      createdAt = saved['createdAt'];
      updatedAt = saved['updatedAt'];
      phase = saved['phase'];
      sequence = saved['sequence'];
    }
  }

  static Map read(File file, String id) {
    final state = fields(jsonDecode(readSmall(file.path)), {
      'version',
      'id',
      'phase',
      'sequence',
      'owner',
      'createdAt',
      'updatedAt',
    });
    final seq = state['sequence'];
    final owner = state['owner'];
    if (state['version'] != 2 ||
        owner is! String ||
        !_handle.hasMatch(owner) ||
        [
          state['createdAt'],
          state['updatedAt'],
        ].any((stamp) => seq == null ? stamp != null : !_timestamp(stamp)) ||
        state['id'] != id ||
        ![
          'allocating',
          'ready',
          'cleaning',
          'clean',
        ].contains(state['phase']) ||
        (state['phase'] == 'allocating'
            ? seq != null
            : seq is! String || !_sequence.hasMatch(seq))) {
      block('Invalid CLI fixture journal');
    }
    return state;
  }

  void _save(String next) {
    _commit(file, id, {
      'version': 2,
      'id': id,
      'owner': owner,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
      'phase': next,
      'sequence': sequence,
    });
    phase = next;
  }

  Map _request(String action, List<String> args, {String table = 'tasks'}) {
    final result = cli([
      'tablesdb',
      action,
      '--database-id',
      'todo',
      '--table-id',
      table,
      ...args,
      if (action != 'delete-row') '--raw',
    ]);
    if (action == 'delete-row') {
      // A 204 marked as JSON may make the CLI exit nonzero after a successful
      // deletion. Never repeat the write here. Reconcile by independent reads.
      deleteAcknowledged = result.exit == 0;
      return const {};
    }
    if (result.exit != 0 || result.output.length > 65536)
      block('CLI fixture operation unconfirmed');
    final value = jsonDecode(result.output);
    if (value is! Map) block('Invalid CLI row response');
    return value;
  }

  static bool _timestamp(Object? value) =>
      value is String &&
      value.length <= 40 &&
      DateTime.tryParse(value)?.isUtc == true;

  String _check(Map row) {
    final seq = row[r'$sequence'];
    final acl = row[r'$permissions'];
    if (row[r'$id'] != rowId ||
        row[r'$databaseId'] != 'todo' ||
        row[r'$tableId'] != 'tasks' ||
        seq is! String ||
        !_sequence.hasMatch(seq) ||
        !_timestamp(row[r'$createdAt']) ||
        !_timestamp(row[r'$updatedAt']) ||
        (sequence != null &&
            (seq != sequence ||
                row[r'$createdAt'] != createdAt ||
                row[r'$updatedAt'] != updatedAt)) ||
        acl is! List ||
        acl.length != permissions.length ||
        !permissions.every(acl.contains) ||
        data.entries.any((field) => row[field.key] != field.value)) {
      block('Unverified CLI fixture ownership');
    }
    return seq;
  }

  bool _exists(Map<String, String> filters, {String table = 'tasks'}) {
    final page = _request('list-rows', [
      for (final e in filters.entries) ...[
        '--queries',
        jsonEncode({
          'method': 'equal',
          'attribute': e.key,
          'values': [e.value],
        }),
      ],
    ], table: table);
    final rows = page['rows'];
    if (rows is! List ||
        rows.length > 1 ||
        page['total'] is! int ||
        page['total'] != rows.length) {
      block('Unexpected CLI fixture inventory');
    }
    if (rows.isEmpty) return false;
    // An incomplete task must never own a receipt. Do not adopt or delete it.
    if (table != 'tasks') block('Unexpected completion receipt');
    if (rows.single is! Map) block('Malformed CLI fixture row');
    _check(rows.single as Map);
    return true;
  }

  bool _present() {
    final scope = {'runId': id, 'ownerId': owner};
    _exists({r'$id': rowId}, table: 'completion_receipts');
    _exists(scope, table: 'completion_receipts');
    _exists({'taskId': rowId}, table: 'completion_receipts');
    final scoped = _exists(scope);
    if (scoped != _exists({r'$id': rowId}))
      block('Conflicting CLI fixture reads');
    return scoped;
  }

  void _get() => _check(_request('get-row', ['--row-id', rowId]));

  @override
  Map<String, Object> plan() => blueprint;

  @override
  void prepare() {
    if (phase == 'ready') return verify();
    if (file.existsSync()) block('Retired or unconfirmed CLI allocation');
    _checkContext();
    if (_present()) block('Fixture allocation already exists');
    _save('allocating');
    final created = _request('create-row', [
      '--row-id',
      rowId,
      '--data',
      jsonEncode(data),
      for (final permission in permissions) ...['--permissions', permission],
    ]);
    sequence = _check(created);
    createdAt = created[r'$createdAt'];
    updatedAt = created[r'$updatedAt'];
    _save('ready');
    verify();
  }

  @override
  void verify() {
    _checkContext();
    if (phase != 'ready' || !_present()) block('CLI fixture not ready');
    _get();
  }

  @override
  void cleanup({required bool dryRun}) {
    if (phase == 'allocating') block('Unconfirmed CLI allocation');
    if (phase == 'clean') return verifyClean();
    _checkContext();
    final present = _present();
    if (!present && phase == 'ready') block('Missing CLI allocation');
    if (dryRun) return;
    _save('cleaning');
    if (present) {
      _get();
      _request('delete-row', ['--row-id', rowId, '--force']);
    }
    if (_present()) block('CLI fixture remains');
    // Keep the journal pending through the second independent inventory.
    _checkContext();
    if (_present()) block('Late CLI fixture residue');
    _save('clean');
  }

  @override
  void verifyClean() {
    _checkContext();
    if (phase != 'clean' || _present()) block('CLI cleanup unconfirmed');
  }

  @override
  Map<String, Object> describe() => {
    'phase': phase,
    if (deleteAcknowledged != null) 'deleteAcknowledged': deleteAcknowledged!,
    if (phase != 'allocating') 'remaining': phase == 'clean' ? 0 : 1,
    'cleanupOrder': phase == 'clean' ? <String>[] : ['task'],
  };
}
