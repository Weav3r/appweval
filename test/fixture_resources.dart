import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/fixtures.dart';

// Only test/appwrite_fixture.dart injects this adapter, inside Bubblewrap.
class LoopbackResources implements FixtureResources {
  LoopbackResources(this.cli);
  final FixtureCli cli;
  static const team = 'borrowed-team';
  static const database = 'lifecycle';

  Never _reject() => throw const FormatException('Invalid resource response');

  Map _read(List<String> args) {
    final result = cli([...args, '--raw']);
    if (result.exit != 0 || result.output.length > 65536) _reject();
    final value = jsonDecode(result.output);
    if (value is! Map) _reject();
    return value;
  }

  @override
  void checkContext() {
    checkCliIdentity(
      cli,
      endpoint: 'http://127.0.0.1:32721/v1',
      actor: 'fixture-operator',
      project: 'fixture-test',
      organization: 'fixture-org',
    );
    final borrowed = _read(['teams', 'get', '--team-id', team]);
    final db = _read(['tablesdb', 'get', '--database-id', database]);
    if (borrowed[r'$id'] != team ||
        borrowed['name'] != 'Synthetic team' ||
        borrowed[r'$createdAt'] != '2025-01-01T00:00:00Z' ||
        db[r'$id'] != database ||
        db['enabled'] != true)
      _reject();
    for (final table in ['primary', 'dependent']) {
      final meta = _read([
        'tablesdb',
        'get-table',
        '--database-id',
        database,
        '--table-id',
        table,
      ]);
      if (meta[r'$id'] != table ||
          meta['databaseId'] != database ||
          meta['enabled'] != true ||
          meta['rowSecurity'] != true ||
          !_exactList(meta[r'$permissions']))
        _reject();
    }
  }

  bool _exactList(Object? values, [String? only]) =>
      values is List &&
      (only == null
          ? values.isEmpty
          : values.length == 1 && values.single == only);

  Map<String, String> _data(FixtureResource kind, String id) => {
    'runId': id,
    'actorId': id,
    'teamId': team,
    if (kind == FixtureResource.dependent) 'primaryId': id,
  };

  String _rowId(FixtureSlot slot, String handle) =>
      slot.kind == FixtureResource.dependent
      ? 'd${slot.index}${handle.substring(3)}'
      : handle;

  String _validate(FixtureSlot slot, String id, Map item) {
    final kind = slot.kind;
    final created = item[r'$createdAt'];
    if (item[r'$id'] != _rowId(slot, id) ||
        created is! String ||
        DateTime.tryParse(created)?.isUtc != true)
      _reject();
    switch (kind) {
      case FixtureResource.actor:
        if (item['name'] != id ||
            item['status'] != true ||
            !_exactList(item['labels']))
          _reject();
      case FixtureResource.membership:
        if (item['userId'] != id ||
            item['teamId'] != team ||
            item['confirm'] != true ||
            !_exactList(item['roles'], 'member'))
          _reject();
      case FixtureResource.primary:
      case FixtureResource.dependent:
        final seq = item[r'$sequence'];
        if (item[r'$databaseId'] != database ||
            item[r'$tableId'] != kind.name ||
            seq is! String ||
            !RegExp(r'^[1-9][0-9]*$').hasMatch(seq) ||
            !_exactList(item[r'$permissions'], 'read("user:$id")') ||
            _data(kind, id).entries.any((e) => item[e.key] != e.value))
          _reject();
        return '$created:$seq';
    }
    return created;
  }

  List<Map> _pages(List<String> args, String key, int maximum) =>
      fixtureInventory(
        key: key,
        maximum: maximum,
        pageSize: 2,
        fetch: (after) => _read([
          ...args,
          '--queries',
          jsonEncode({'method': 'orderAsc', 'attribute': r'$id'}),
          '--queries',
          jsonEncode({
            'method': 'limit',
            'values': [2],
          }),
          if (after != null) ...[
            '--queries',
            jsonEncode({
              'method': 'cursorAfter',
              'values': [after],
            }),
          ],
        ]),
      );

  @override
  void checkWorkerIdle() {
    const worker = 'fixture-worker';
    const deployment = 'fixture-build';
    final meta = _read(['functions', 'get', '--function-id', worker]);
    if (meta[r'$id'] != worker ||
        meta['deploymentId'] != deployment ||
        meta['logging'] != true)
      _reject();
    final executions = _pages(
      ['functions', 'list-executions', '--function-id', worker],
      'executions',
      32,
    );
    for (final job in executions) {
      if (job['functionId'] != worker ||
          job['deploymentId'] != deployment ||
          job['status'] != 'completed')
        _reject();
    }
  }

  // Only the sandbox client can hand off a session. Inventory alone is never
  // proof of ownership, even when exactly one session belongs to this user.
  String? _session(String handle, String created) {
    final page = _read([
      'users',
      'list-sessions',
      '--user-id',
      handle,
      '--total=true',
    ]);
    final sessions = page['sessions'];
    if (sessions is! List ||
        page['total'] is! int ||
        page['total'] != sessions.length ||
        sessions.length > 1)
      _reject();
    if (sessions.isEmpty) return null;
    final receipt = File('/work/$handle.session');
    if (FileSystemEntity.typeSync(receipt.path, followLinks: false) !=
            FileSystemEntityType.file ||
        receipt.lengthSync() > 512)
      _reject();
    final record = jsonDecode(receipt.readAsStringSync());
    final row = sessions.single;
    if (record is! Map ||
        record.length != 3 ||
        record['actor'] != handle ||
        record['created'] != created ||
        row is! Map ||
        row['userId'] != handle ||
        row[r'$id'] != record['sid'])
      _reject();
    final sid = record['sid'];
    if (sid is! String || !RegExp(r'^[a-f0-9]{24}$').hasMatch(sid)) _reject();
    return sid;
  }

  ({String handle, String created, String sid})? _active;
  String? _actorStamp;
  bool get wouldRevokeSession => _active != null;

  @override
  List<FixtureObservation?> inspect(FixtureResource kind, String handle) {
    final (args, key, field) = switch (kind) {
      FixtureResource.actor => (['users', 'list'], 'users', r'$id'),
      FixtureResource.membership => (
        ['teams', 'list-memberships', '--team-id', team],
        'memberships',
        'userId',
      ),
      _ => (
        [
          'tablesdb',
          'list-rows',
          '--database-id',
          database,
          '--table-id',
          kind.name,
        ],
        'rows',
        'runId',
      ),
    };
    final ids = [
      for (var i = 0; i < kind.count; i++)
        _rowId((kind: kind, index: i), handle),
    ];
    List<FixtureObservation?>? previous;
    for (final attribute in {
      field,
      if (kind == FixtureResource.dependent) 'primaryId',
      r'$id',
    }) {
      final query = [
        ...args,
        '--queries',
        jsonEncode({
          'method': 'equal',
          'attribute': attribute,
          'values': attribute == r'$id' ? ids : [handle],
        }),
      ];
      final items = _pages(query, key, kind.count);
      final current = List<FixtureObservation?>.filled(kind.count, null);
      for (final item in items) {
        final index = ids.indexOf(item[r'$id']);
        if (index < 0) _reject();
        final gate = item['workerOpen'];
        if (kind == FixtureResource.primary && gate is! bool) _reject();
        current[index] = (
          stamp: _validate((kind: kind, index: index), handle, item),
          workerOpen: kind == FixtureResource.primary ? gate as bool : null,
        );
      }
      if (previous != null) {
        for (var i = 0; i < kind.count; i++) {
          if (previous[i] != current[i]) _reject();
        }
      }
      previous = current;
    }
    if (kind == FixtureResource.actor) {
      _active = null;
      final created = previous!.single?.stamp;
      _actorStamp = created;
      if (created != null) {
        final sid = _session(handle, created);
        if (sid != null) _active = (handle: handle, created: created, sid: sid);
      }
    }
    if (kind == FixtureResource.primary &&
        _active != null &&
        previous!.single?.workerOpen != true)
      _reject();
    return previous!;
  }

  @override
  String create(FixtureSlot slot, String handle) {
    final kind = slot.kind;
    final args = switch (kind) {
      FixtureResource.actor => [
        'users',
        'create',
        '--user-id',
        handle,
        '--name',
        handle,
      ],
      FixtureResource.membership => [
        'teams',
        'create-membership',
        '--team-id',
        team,
        '--membership-id',
        handle,
        '--user-id',
        handle,
        '--roles',
        'member',
      ],
      _ => [
        'tablesdb',
        'create-row',
        '--database-id',
        database,
        '--table-id',
        kind.name,
        '--row-id',
        _rowId(slot, handle),
        '--data',
        jsonEncode({
          ..._data(kind, handle),
          if (kind == FixtureResource.primary) 'workerOpen': true,
        }),
        '--permissions',
        'read("user:$handle")',
      ],
    };
    return _validate(slot, handle, _read(args));
  }

  @override
  void closeWorkerGate(String handle) {
    // The lifecycle has persisted fencing intent and checked the full graph.
    // After interruption, a fresh inventory skips an already-revoked session.
    final active = _active;
    if (active != null) {
      if (active.handle != handle ||
          _session(handle, active.created) != active.sid)
        _reject();
      cli([
        'users',
        'delete-session',
        '--user-id',
        handle,
        '--session-id',
        active.sid,
        '--force',
      ]);
      if (_session(handle, active.created) != null) _reject();
      _active = null;
    }
    // A lost acknowledgement is resolved by the lifecycle's full readback.
    cli([
      'tablesdb',
      'update-row',
      '--database-id',
      database,
      '--table-id',
      'primary',
      '--row-id',
      handle,
      '--data',
      jsonEncode({'workerOpen': false}),
      '--raw',
    ]);
  }

  @override
  void delete(FixtureSlot slot, String handle) {
    final kind = slot.kind;
    if (_active != null) _reject();
    if (kind == FixtureResource.actor) {
      final expected = _actorStamp;
      if (expected == null ||
          inspect(kind, handle).single?.stamp != expected ||
          _active != null)
        _reject();
    }
    final args = switch (kind) {
      FixtureResource.actor => ['users', 'delete', '--user-id', handle],
      FixtureResource.membership => [
        'teams',
        'delete-membership',
        '--team-id',
        team,
        '--membership-id',
        handle,
      ],
      _ => [
        'tablesdb',
        'delete-row',
        '--database-id',
        database,
        '--table-id',
        kind.name,
        '--row-id',
        _rowId(slot, handle),
      ],
    };
    // The lifecycle verifies absence even when the CLI reports an error.
    cli([...args, '--force']);
  }
}
