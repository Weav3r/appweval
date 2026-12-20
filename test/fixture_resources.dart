import 'dart:convert';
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

  String _validate(FixtureResource kind, String id, Map item) {
    final created = item[r'$createdAt'];
    if (item[r'$id'] != id ||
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

  @override
  String? inspect(FixtureResource kind, String handle) {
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
    String? stamp;
    for (final attribute in {field, r'$id'}) {
      final page = _read([
        ...args,
        '--queries',
        jsonEncode({
          'method': 'equal',
          'attribute': attribute,
          'values': [handle],
        }),
      ]);
      final items = page[key];
      if (items is! List ||
          items.length > 1 ||
          page['total'] is! int ||
          page['total'] != items.length)
        _reject();
      if (items.isNotEmpty && items.single is! Map) _reject();
      final current = items.isEmpty
          ? null
          : _validate(kind, handle, items.single);
      if (attribute != field && current != stamp) _reject();
      stamp = current;
    }
    return stamp;
  }

  @override
  String create(FixtureResource kind, String handle) {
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
        handle,
        '--data',
        jsonEncode(_data(kind, handle)),
        '--permissions',
        'read("user:$handle")',
      ],
    };
    return _validate(kind, handle, _read(args));
  }

  @override
  void delete(FixtureResource kind, String handle) {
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
        handle,
      ],
    };
    // The lifecycle verifies absence even when the CLI reports an error.
    cli([...args, '--force']);
  }
}
