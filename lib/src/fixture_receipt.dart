part of 'fixtures.dart';

// Consumer output is a claim, never a journal or permission to mutate rows.
class _FixtureReceipt {
  final FixtureReadPolicy policy;
  final String database, run, owner, fingerprint;
  final Map<String, Set<String>> ids;
  _FixtureReceipt(
    this.policy,
    this.database,
    this.run,
    this.owner,
    this.ids,
    this.fingerprint,
  );

  static String _id(Object? value) {
    if (value is! String ||
        !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,35}$').hasMatch(value)) {
      block('Invalid fixture receipt identifier');
    }
    return value;
  }

  static _FixtureReceipt read(
    String base,
    String path,
    OperatorGrant grant,
    String operatorId,
  ) {
    final policy = grant.fixtureRead ?? block('No approved fixture read scope');
    final database = grant.target.database!.id;
    if (!path.endsWith('.json') || path.split('/').last == 'appwrite.json') {
      block('Expected a local fixture receipt JSON file');
    }
    final text = readSmall(local(base, relative(path)));
    final data = fields(jsonDecode(text), {
      'version',
      'project',
      'database',
      'tenant',
      'run',
      'owner',
      'rows',
    });
    final owner = _id(data['owner']);
    if (data['version'] is! int ||
        data['version'] != 1 ||
        data['project'] != grant.target.project ||
        data['database'] != database ||
        data['tenant'] != policy.tenant ||
        owner == operatorId) {
      block('Fixture receipt scope mismatch');
    }
    final rows = fields(data['rows'], policy.tables.keys.toSet());
    final ids = <String, Set<String>>{};
    var remaining = 64;
    for (final table in policy.tables.keys) {
      final values = rows[table];
      if (values is! List || values.isEmpty || values.length > remaining) {
        block('Incomplete or oversized fixture receipt');
      }
      final unique = values.map(_id).toSet();
      if (unique.length != values.length) block('Duplicate fixture row');
      ids[table] = unique;
      remaining -= values.length;
    }
    return _FixtureReceipt(
      policy,
      database,
      _id(data['run']),
      owner,
      ids,
      digest(text),
    );
  }

  // Check both directions: a run scan catches unreported rows; exact IDs
  // catch rows whose run tag changed or disappeared, including after cleanup.
  int verify(FixtureCli cli, {required bool absent}) {
    var count = 0;
    for (final entry in policy.tables.entries) {
      final table = entry.key;
      final shape = entry.value;
      final expected = ids[table]!;
      final permissions = shape.permissions
          .map((s) => s.replaceAll('{owner}', owner))
          .toSet();
      final stamps = <String, String>{};
      for (final field in [shape.runField, r'$id']) {
        final rows = fixtureInventory(
          key: 'rows',
          pageSize: 16,
          maximum: 64,
          fetch: (after) => _inspectCli(cli, [
            'tablesdb',
            'list-rows',
            '--database-id',
            database,
            '--table-id',
            table,
            for (final query in [
              {
                'method': 'equal',
                'attribute': field,
                'values': field == r'$id' ? expected.toList() : [run],
              },
              {
                'method': 'select',
                'values': [
                  r'$id',
                  r'$databaseId',
                  r'$tableId',
                  r'$sequence',
                  r'$updatedAt',
                  r'$permissions',
                  shape.runField,
                  shape.ownerField,
                  shape.tenantField,
                ],
              },
              {'method': 'orderAsc', 'attribute': r'$id'},
              {
                'method': 'limit',
                'values': [16],
              },
              if (after != null)
                {
                  'method': 'cursorAfter',
                  'values': [after],
                },
            ]) ...['--queries', jsonEncode(query)],
          ]),
        );
        if (absent) {
          if (rows.isNotEmpty) block('Fixture residue detected');
          continue;
        }
        if (rows.length != expected.length)
          block('Fixture inventory count mismatch');
        for (final row in rows) {
          final id = row[r'$id'] as String;
          final acl = row[r'$permissions'];
          final seq = row[r'$sequence'];
          final updated = row[r'$updatedAt'];
          if (!expected.contains(id) ||
              row[r'$databaseId'] != database ||
              row[r'$tableId'] != table ||
              row[shape.runField] != run ||
              row[shape.ownerField] != owner ||
              row[shape.tenantField] != policy.tenant ||
              acl is! List ||
              acl.length != permissions.length ||
              !acl.toSet().containsAll(permissions) ||
              seq is! String ||
              !RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(seq) ||
              updated is! String ||
              DateTime.tryParse(updated)?.isUtc != true) {
            block('Fixture row scope or permissions mismatch');
          }
          final stamp = '$seq:$updated';
          if (field == r'$id' && stamps[id] != stamp)
            block('Fixture row changed during verification');
          stamps[id] = stamp;
        }
      }
      count += stamps.length;
    }
    return count;
  }
}
