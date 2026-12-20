part of 'fixtures.dart';

void _waitReady(
  int stage,
  String database,
  List<Map> tables,
  Map Function(String, [List<String>]) read,
) {
  for (var attempt = 0; attempt < 40; attempt++) {
    var ready = true;
    for (final table in tables) {
      final id = table['id'] as String;
      if (stage == 0) {
        final collection = read('get-collection', ['--collection-id', id]);
        ready &=
            collection[r'$id'] == id &&
            collection['databaseId'] == database &&
            collection['enabled'] == true &&
            collection['documentSecurity'] == true &&
            collection[r'$permissions'] is List &&
            (collection[r'$permissions'] as List).isEmpty;
      } else {
        final response = read('list-attributes', ['--collection-id', id]);
        final actual = response['attributes'];
        final expected = <Map>[
          ...(table['columns'] as List).cast<Map>(),
          if (stage >= 2)
            ...(table['relationshipExpectations'] as List).cast<Map>(),
        ];
        ready &=
            actual is List &&
            actual.length == expected.length &&
            _attributesMatch(actual, expected);
        if (stage == 3) {
          final indexRows = read('list-indexes', [
            '--collection-id',
            id,
          ])['indexes'];
          final indexes = table['indexes'] as List;
          ready &=
              indexRows is List &&
              indexRows.length == indexes.length &&
              _indexesMatch(indexRows, indexes);
        }
      }
    }
    if (ready) return;
    if (attempt != 39) sleep(const Duration(milliseconds: 250));
  }
  throw RunnerFault(
    'Schema readiness stage $stage timed out; journal unresolved',
  );
}

bool _attributesMatch(List actual, List<Map> expected) {
  for (final spec in expected) {
    final row = actual
        .whereType<Map>()
        .where((r) => r['key'] == spec['key'])
        .toList();
    if (row.length != 1) return false;
    final value = row.single;
    if (value['status'] != 'available') return false;
    if (spec.containsKey('relationType')) {
      if (value['type'] != 'relationship' ||
          value['relationType'] != spec['relationType'] ||
          value['relatedCollection'] != spec['relatedCollection'] ||
          value['twoWay'] != spec['twoWay'] ||
          value['twoWayKey'] != spec['twoWayKey'] ||
          value['onDelete'] != spec['onDelete'])
        return false;
    } else if (value['type'] !=
            (spec['kind'] == 'enum' || spec['kind'] == 'url'
                ? 'string'
                : spec['kind']) ||
        (spec['kind'] == 'enum' && value['format'] != 'enum') ||
        (spec['kind'] == 'url' && value['format'] != 'url') ||
        value['required'] != spec['required'] ||
        value['array'] != spec['array'] ||
        (spec['kind'] == 'string' &&
            (value['size'] != spec['size'] ||
                value['encrypt'] != spec['encrypt'])) ||
        (spec['kind'] == 'enum' &&
            jsonEncode(value['elements']) != jsonEncode(spec['elements'])) ||
        (spec['kind'] == 'integer' &&
            value['min'] != spec['min'] &&
            spec['min'] != -9223372036854775808) ||
        (spec['kind'] == 'integer' &&
            value['max'] != spec['max'] &&
            spec['max'] != 9223372036854775807) ||
        (spec['default'] != null && value['default'] != spec['default']))
      return false;
  }
  return true;
}

bool _indexesMatch(List actual, List expected) {
  for (final spec in expected) {
    final rows = actual
        .whereType<Map>()
        .where((r) => r['key'] == spec['key'])
        .toList();
    if (rows.length != 1) return false;
    final row = rows.single;
    final lengths = row['lengths'];
    final harmlessLengths =
        lengths == null ||
        (lengths is List &&
            (lengths.isEmpty ||
                lengths.every((value) => value == null || value == 0)));
    if (row['status'] != 'available' ||
        row['type'] != spec['type'] ||
        jsonEncode(row['attributes']) != jsonEncode(spec['attributes']) ||
        jsonEncode(row['orders']) != jsonEncode(spec['orders']) ||
        !harmlessLengths)
      return false;
  }
  return true;
}

// The caller must supply tables from schemaPlan's digest-verified catalog and
// must complete CLI identity checks before entering this adapter.
Map<String, Object> applyReviewedSchema({
  required String database,
  required String catalogSha256,
  required List<Map> tables,
  required List<String> Function(List<String>) arguments,
  required ({int exit, String output}) Function(List<String>) cli,
  required String journalPath,
}) {
  Map _json(List<String> command) {
    final result = cli(arguments([...command, '--raw']));
    if (result.exit != 0 || result.output.length > 65536) {
      block('Schema operation failed or acknowledgement is ambiguous');
    }
    try {
      final value = jsonDecode(result.output);
      if (value is Map) return value;
    } on FormatException {
      // Raw CLI output is intentionally not included in errors or reports.
    }
    block('Malformed schema response');
  }

  Map _read(String action, [List<String> flags = const []]) =>
      _json(['databases', action, '--database-id', database, ...flags]);

  final journal = File(journalPath);
  if (FileSystemEntity.typeSync(journalPath, followLinks: false) !=
      FileSystemEntityType.notFound) {
    block('Schema journal exists; reconcile manually, never rerun apply');
  }
  final db = _read('get');
  if (db[r'$id'] != database || db['enabled'] != true) {
    block('Exact enabled database preflight failed');
  }
  final inventory = _read('list-collections');
  final collections = inventory['collections'];
  final total = inventory['total'];
  if (collections is! List || total is! int || total != collections.length) {
    block('Database inventory is inconsistent');
  }
  if (collections.isNotEmpty) block('Database is not empty');

  final operations = <List<String>>[];
  final collectionIds = <String>[];
  final tableById = <String, Map>{};
  for (final table in tables) {
    final id = table['id'] as String;
    collectionIds.add(id);
    tableById[id] = table;
    operations.add([
      'databases',
      'create-collection',
      '--database-id',
      database,
      '--collection-id',
      id,
      '--name',
      table['name'] as String,
      '--document-security=true',
      '--enabled=true',
      '--raw',
    ]);
  }
  final collectionCount = operations.length;
  for (final table in tables) {
    final id = table['id'] as String;
    for (final column in table['columns'] as List) {
      final kind = column['kind'] as String;
      final flags = <String>[
        '--key=${column['key']}',
        '--required=${column['required']}',
        '--array=${column['array']}',
      ];
      if (kind == 'string')
        flags.addAll([
          '--size=${column['size']}',
          '--encrypt=${column['encrypt']}',
        ]);
      if (kind == 'enum')
        flags.addAll((column['elements'] as List).map((x) => '--elements=$x'));
      if (kind == 'integer') {
        if (column['min'] != null && column['min'] != -9223372036854775808)
          flags.add('--min=${column['min']}');
        if (column['max'] != null && column['max'] != 9223372036854775807)
          flags.add('--max=${column['max']}');
      }
      if (column['default'] != null)
        flags.add('--xdefault=${column['default']}');
      operations.add([
        'databases',
        'create-$kind-attribute',
        '--database-id',
        database,
        '--collection-id',
        id,
        ...flags,
        '--raw',
      ]);
    }
  }
  final attributeEnd = operations.length;
  for (final table in tables) {
    final id = table['id'] as String;
    for (final relation in table['relationships'] as List) {
      if (relation['side'] != 'parent' ||
          !tableById.containsKey(relation['relatedCollection'])) {
        block('Invalid parent relationship');
      }
      operations.add([
        'databases',
        'create-relationship-attribute',
        '--database-id',
        database,
        '--collection-id',
        id,
        '--key=${relation['key']}',
        '--related-collection-id=${relation['relatedCollection']}',
        '--type=${relation['relationType']}',
        '--two-way=${relation['twoWay']}',
        if (relation['twoWayKey'] != null)
          '--two-way-key=${relation['twoWayKey']}',
        '--on-delete=${relation['onDelete']}',
        '--raw',
      ]);
    }
  }
  final relationshipEnd = operations.length;
  for (final table in tables) {
    final id = table['id'] as String;
    for (final index in table['indexes'] as List) {
      operations.add([
        'databases',
        'create-index',
        '--database-id',
        database,
        '--collection-id',
        id,
        '--key=${index['key']}',
        '--type=${index['type']}',
        for (final field in index['attributes']) '--attributes=$field',
        for (final order in index['orders']) '--orders=$order',
        '--raw',
      ]);
    }
  }
  final indexEnd = operations.length;
  // Write-ahead journal before the first mutation. Any pre-existing file,
  // including a completed journal, requires explicit human reconciliation.
  journal.createSync(exclusive: true);
  journal.writeAsStringSync(
    jsonEncode({
      'version': 1,
      'state': 'applying',
      'database': database,
      'catalogSha256': catalogSha256,
      'next': 0,
      'total': operations.length,
    }),
    flush: true,
  );
  final mode = Process.runSync('/usr/bin/chmod', [
    '600',
    journalPath,
  ], includeParentEnvironment: false);
  if (mode.exitCode != 0) throw RunnerFault('Cannot protect schema journal');
  try {
    for (var i = 0; i < operations.length; i++) {
      // The operation index is persisted before every mutation. A crash or lost
      // response therefore quarantines the entire attempt instead of retrying.
      journal.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'state': 'unresolved',
          'database': database,
          'catalogSha256': catalogSha256,
          'next': i,
          'total': operations.length,
        }),
        flush: true,
      );
      final result = cli(arguments(operations[i]));
      if (result.exit != 0 || result.output.length > 65536) {
        throw RunnerFault(
          'Schema mutation unresolved; inspect private operator journal',
        );
      }
      try {
        jsonDecode(result.output);
      } on FormatException {
        throw RunnerFault(
          'Schema mutation acknowledgement malformed; unresolved',
        );
      }
      journal.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'state': 'acknowledged',
          'database': database,
          'catalogSha256': catalogSha256,
          'next': i + 1,
          'total': operations.length,
        }),
        flush: true,
      );
      if (i + 1 == collectionCount ||
          i + 1 == attributeEnd ||
          i + 1 == relationshipEnd ||
          i + 1 == indexEnd) {
        final stage = i + 1 == collectionCount
            ? 0
            : i + 1 == attributeEnd
            ? 1
            : i + 1 == relationshipEnd
            ? 2
            : 3;
        _waitReady(stage, database, tables, _read);
      }
    }
    _waitReady(0, database, tables, _read);
    _waitReady(3, database, tables, _read);
    // Exact per-collection readback includes scalar and generated relationship
    // attributes and every index key; unexpected extras are unresolved drift.
    for (final table in tables) {
      final id = table['id'] as String;
      final actual = _read('list-attributes', ['--collection-id', id]);
      final attrs = actual['attributes'];
      final expectedKeys = <String>{
        for (final column in table['columns'] as List) column['key'] as String,
        for (final relation in table['relationshipExpectations'] as List)
          relation['key'] as String,
      };
      if (attrs is! List ||
          attrs.length != expectedKeys.length ||
          attrs.any(
            (row) => row is! Map || !expectedKeys.contains(row['key']),
          )) {
        block('Final attribute readback mismatch; unresolved');
      }
      final indexes = _read('list-indexes', ['--collection-id', id])['indexes'];
      final expectedIndexes = <String>{
        for (final index in table['indexes'] as List) index['key'] as String,
      };
      if (indexes is! List ||
          indexes.length != expectedIndexes.length ||
          indexes.any(
            (row) => row is! Map || !expectedIndexes.contains(row['key']),
          )) {
        block('Final index readback mismatch; unresolved');
      }
    }
    // Exact inventory readback: expected collection IDs and no additions.
    final finalInventory = _read('list-collections');
    final rows = finalInventory['collections'];
    if (rows is! List ||
        finalInventory['total'] != rows.length ||
        rows.length != collectionIds.length ||
        rows.any(
          (row) => row is! Map || !collectionIds.contains(row[r'$id']),
        )) {
      block('Final schema readback mismatch; unresolved');
    }
    journal.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'state': 'complete',
        'database': database,
        'catalogSha256': catalogSha256,
        'next': operations.length,
        'total': operations.length,
      }),
      flush: true,
    );
    return {
      'database': database,
      'catalogSha256': catalogSha256,
      'collections': collectionCount,
      'attributes': attributeEnd - collectionCount,
      'generatedInverses': tables.fold<int>(
        0,
        (count, table) =>
            count +
            (table['relationshipExpectations'] as List)
                .where((row) => row['side'] == 'child')
                .length,
      ),
      'relationships': relationshipEnd - attributeEnd,
      'indexes': indexEnd - relationshipEnd,
      'readback': 'exact collection inventory',
      'journal': 'private',
    };
  } on RunnerFault {
    rethrow;
  } on Object {
    throw RunnerFault('Schema apply unresolved; private journal retained');
  }
}
