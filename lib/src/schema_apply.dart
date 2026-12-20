part of 'fixtures.dart';

bool _privateCollection(Map row, String database, Map table) =>
    row[r'$id'] == table['id'] &&
    row['databaseId'] == database &&
    row['name'] == table['name'] &&
    row['enabled'] == true &&
    row['documentSecurity'] == true &&
    row[r'$permissions'] is List &&
    (row[r'$permissions'] as List).isEmpty;

bool _matchesDefinition(Map row, Map spec, bool index) {
  if (row['key'] != spec['key']) return false;
  if (index) {
    final lengths = row['lengths'];
    if (lengths != null &&
        (lengths is! List ||
            lengths.isNotEmpty &&
                (lengths.length != spec['attributes'].length ||
                    lengths.any((n) => n != null && (n is! int || n != 0)))))
      return false;
    return row['type'] == spec['type'] &&
        jsonEncode(row['attributes']) == jsonEncode(spec['attributes']) &&
        jsonEncode(row['orders']) == jsonEncode(spec['orders']);
  }
  if (spec.containsKey('relationType')) {
    return row['type'] == 'relationship' &&
        [
          'side',
          'relationType',
          'relatedCollection',
          'twoWay',
          'onDelete',
          if (spec['twoWay'] == true) 'twoWayKey',
        ].every((key) => row[key] == spec[key]);
  }
  final formatted = const {'url', 'enum'}.contains(spec['kind']);
  if (row['type'] != (formatted ? 'string' : spec['kind']) ||
      (row['format'] ?? '') != (formatted ? spec['kind'] : ''))
    return false;
  for (final key in [
    'required',
    'array',
    'default',
    'size',
    'encrypt',
    'min',
    'max',
    'elements',
  ]) {
    if (key != 'default' && !spec.containsKey(key)) continue;
    // CLI 28 serializes large integer bounds as decimal strings. Compare
    // canonical digits directly; converting through double would lose bits.
    if (spec['kind'] == 'integer' &&
        const {'min', 'max', 'default'}.contains(key) &&
        spec[key] is int &&
        row[key] == spec[key].toString())
      continue;
    if (jsonEncode(row[key]) != jsonEncode(spec[key])) return false;
  }
  return true;
}

// Only explicitly pending resources can be polled. Missing pages, drift and
// failed builds stop the attempt without issuing any further DDL.
void _waitForDefinitions(Map Function() fetch, String field, List specs) {
  for (var attempt = 0; attempt < 40; attempt++) {
    final page = fetch();
    final rows = page[field];
    if (rows is! List ||
        page['total'] is! int ||
        page['total'] != rows.length ||
        rows.length != specs.length)
      block('Unexpected schema inventory');
    var ready = true;
    for (final spec in specs) {
      final row = rows.whereType<Map>().singleWhere(
        (r) => r['key'] == spec['key'],
      );
      if (!_matchesDefinition(row, spec, field == 'indexes'))
        block('Schema definition drift');
      if (row['status'] == 'processing') {
        ready = false;
      } else if (row['status'] != 'available') {
        block('Unexpected schema status');
      }
    }
    if (ready) return;
    if (attempt < 39) sleep(const Duration(milliseconds: 250));
  }
  throw RunnerFault('Schema readiness timed out; journal unresolved');
}

// Only the operator supplies authenticated CLI access and digest-checked tables.
Map<String, Object> applyReviewedSchema({
  required String database,
  required String catalogSha256,
  required List<Map> tables,
  required List<String> Function(List<String>) arguments,
  required FixtureCli cli,
  required String journalPath,
  int? reconciledScalars,
}) {
  Map request(List<String> command) {
    final result = cli(arguments(command));
    // Collection inventory includes nested attributes and indexes.
    final limit = command[1] == 'list-collections' ? 524288 : 65536;
    if (result.exit == 0 && result.output.length <= limit) {
      try {
        final value = jsonDecode(result.output);
        if (value is Map) return value;
      } on FormatException {
        /* Never surface raw output. */
      }
    }
    block('Schema CLI request failed or returned an ambiguous response');
  }

  Map read(String action, [String? id]) => request([
    'databases',
    action,
    '--database-id',
    database,
    if (id != null) ...['--collection-id', id],
    '--raw',
  ]);
  void checkDatabase() {
    final db = read('get');
    if (db[r'$id'] != database || db['enabled'] != true)
      block('Exact enabled database preflight failed');
  }

  void inventory(Set<String> expected) {
    final page = read('list-collections');
    final rows = page['collections'];
    if (rows is! List ||
        page['total'] is! int ||
        page['total'] != rows.length ||
        rows.length != expected.length ||
        !rows.every((r) => r is Map && expected.remove(r[r'$id']))) {
      block('Unexpected database collection inventory');
    }
  }

  final journal = File(journalPath);
  final kind = FileSystemEntity.typeSync(journalPath, followLinks: false);
  if (reconciledScalars == null && kind != FileSystemEntityType.notFound) {
    block('Schema journal exists; reconcile manually, never rerun apply');
  }
  // Bind once, immediately before each request, to detect changed links.
  final stages = schemaStages(tables, database, (args) => args);
  final byId = {for (final table in tables) table['id'] as String: table};
  void verify(String stage) {
    for (final entry in byId.entries) {
      final id = entry.key;
      final table = entry.value;
      if (stage == 'collections') {
        if (!_privateCollection(read('get-collection', id), database, table))
          block('Collection drift');
        continue;
      }
      _waitForDefinitions(() => read('list-attributes', id), 'attributes', [
        ...table['columns'],
        if (stage != 'attributes') ...table['relationshipExpectations'],
      ]);
      if (stage == 'indexes') {
        _waitForDefinitions(
          () => read('list-indexes', id),
          'indexes',
          table['indexes'],
        );
      }
    }
  }

  var next = 0;
  final total = stages.values.expand((commands) => commands).length;
  String event(String state, int next) =>
      jsonEncode({
        'version': 1,
        'database': database,
        'catalogSha256': catalogSha256,
        'state': state,
        'next': next,
        'total': total,
      }) +
      '\n';
  void record(String state) => journal.writeAsStringSync(
    event(state, next),
    mode: FileMode.append,
    flush: true,
  );
  if (reconciledScalars == null) {
    checkDatabase();
    inventory(<String>{});
    journal.createSync(exclusive: true);
  } else {
    // One explicitly reconciled interruption, not a general retry mechanism.
    final attrs = stages['attributes']!;
    if (kind != FileSystemEntityType.file ||
        journal.statSync().mode & 0x1ff != 0x180 ||
        reconciledScalars < 1 ||
        reconciledScalars > attrs.length ||
        attrs[reconciledScalars -
                1][attrs[reconciledScalars - 1].indexOf('--key') + 1] !=
            'numericId')
      block('Unexpected continuation boundary');
    next = tables.length + reconciledScalars;
    final expected = StringBuffer();
    for (var i = 0; i < next; i++) {
      expected.write(event('unresolved', i));
      if (i + 1 < next) expected.write(event('acknowledged', i + 1));
    }
    void checkJournal() {
      if (journal.lengthSync() != expected.length ||
          journal.readAsStringSync() != expected.toString())
        block('Continuation journal mismatch');
    }

    checkJournal();
    checkDatabase();
    inventory(byId.keys.toSet());
    verify('collections');
    var remaining = reconciledScalars;
    for (final entry in byId.entries) {
      final columns = (entry.value['columns'] as List).take(remaining).toList();
      remaining -= columns.length;
      _waitForDefinitions(
        () => read('list-attributes', entry.key),
        'attributes',
        columns,
      );
      _waitForDefinitions(
        () => read('list-indexes', entry.key),
        'indexes',
        const [],
      );
    }
    checkJournal();
  }
  try {
    if (Process.runSync('/usr/bin/chmod', [
          '600',
          journalPath,
        ], includeParentEnvironment: false).exitCode !=
        0)
      block('Cannot protect schema journal');
    if (reconciledScalars != null) record('reconciled');
    for (final stage in stages.entries) {
      if (reconciledScalars != null && stage.key == 'collections') continue;
      final skip = stage.key == 'attributes' ? reconciledScalars ?? 0 : 0;
      for (final command in stage.value.skip(skip)) {
        final table = byId[command[command.indexOf('--collection-id') + 1]]!;
        record('unresolved');
        final ack = request(command);
        if (stage.key == 'collections') {
          if (!_privateCollection(ack, database, table))
            block('Unexpected collection acknowledgement');
        } else {
          final key = command[command.indexOf('--key') + 1];
          final field = stage.key == 'attributes' ? 'columns' : stage.key;
          final spec = (table[field] as List).singleWhere(
            (s) => s['key'] == key,
          );
          if (!const {'available', 'processing'}.contains(ack['status']) ||
              !_matchesDefinition(ack, spec, stage.key == 'indexes'))
            block('Unexpected schema acknowledgement');
        }
        next++;
        record('acknowledged');
      }
      verify(stage.key);
    }
    checkDatabase();
    inventory(byId.keys.toSet());
    verify('collections');
    verify('indexes');
    record('complete');
    return {
      'database': database,
      'catalogSha256': catalogSha256,
      for (final stage in stages.entries) stage.key: stage.value.length,
      'generatedInverses': generatedInverses(tables),
      'readback': 'exact collection inventory',
      'journal': 'private',
    };
  } on Object {
    throw RunnerFault(
      'Schema apply unresolved at $next of $total; private journal retained',
    );
  }
}
