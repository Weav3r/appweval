part of 'tables_board.dart';

const _db = 'todo', _tasks = 'tasks', _receipts = 'completion_receipts';
const _pageSize = 25;
final _validId = RegExp(r'^[0-9a-f]{32}$');

// A query can disprove ownership but can never grant it. Only allocations
// confirmed by the SDK (or their frozen journal) may appear in these maps.
class _Retirement {
  final TablesDB tables;
  final String run, actor, handle;
  final Directory? directory;
  final tasks = <String, int>{};
  final receipts = <String, int>{};
  bool _started = false;
  _Retirement(this.tables, this.run, this.actor, this.directory, this.handle);

  Map<String, int> _entries(String table) => switch (table) {
    _tasks => tasks,
    _receipts => receipts,
    _ => throw StateError('Unexpected table'),
  };

  void check(models.Row row, String table, String id, {bool creating = false}) {
    if (row.$databaseId != _db ||
        row.$tableId != table ||
        row.$id != id ||
        row.data['runId'] != run ||
        row.data['ownerId'] != actor ||
        row.$permissions.length != 1 ||
        row.$permissions.single != Permission.read(Role.user(actor)) ||
        row.$sequence < 1 ||
        (!creating && _entries(table)[id] != row.$sequence) ||
        (table == _receipts &&
            (row.data['taskId'] != id || !tasks.containsKey(id)))) {
      throw StateError('Unverified task row');
    }
  }

  void record(models.Row row, String table, String id) {
    if (_started || _entries(table).containsKey(id))
      throw StateError('Invalid allocation');
    check(row, table, id, creating: true);
    _entries(table)[id] = row.$sequence;
  }

  Future<models.Row> read(String table, String id) async {
    final row = await tables.getRow(databaseId: _db, tableId: table, rowId: id);
    check(row, table, id);
    return row;
  }

  Future<void> _requireAbsent(String table, String id) async {
    try {
      await read(table, id);
    } on AppwriteException catch (e) {
      if (e.code == 404 && e.type == 'row_not_found') return;
      rethrow;
    }
    throw StateError('Row remains after cleanup');
  }

  Future<List<String>> _scan(String table) async {
    final known = _entries(table);
    final ids = <String>[];
    int? total;
    do {
      final page = await tables.listRows(
        databaseId: _db,
        tableId: table,
        total: true,
        queries: [
          Query.equal('runId', [run]),
          Query.equal('ownerId', [actor]),
          Query.orderAsc(r'$id'),
          Query.limit(_pageSize),
          if (ids.isNotEmpty) Query.cursorAfter(ids.last),
        ],
      );
      total ??= page.total;
      if (page.total != total ||
          total > known.length ||
          page.rows.length > _pageSize ||
          ids.length + page.rows.length > total ||
          (page.rows.isEmpty && ids.length < total)) {
        throw StateError('Inconsistent cleanup inventory');
      }
      for (final row in page.rows) {
        check(row, table, row.$id);
        if (ids.isNotEmpty && row.$id.compareTo(ids.last) <= 0)
          throw StateError('Cleanup cursor did not advance');
        ids.add(row.$id);
      }
    } while (ids.length < total);
    // A row may have moved to another owner or run, not been deleted. Only
    // accept missing IDs after retirement began and an exact read confirms 404.
    if (ids.length != known.length) {
      if (!_started) throw StateError('Missing allocation');
      for (final id in known.keys.toSet().difference(ids.toSet())) {
        await _requireAbsent(table, id);
      }
    }
    return ids;
  }

  Future<({int tasks, int receipts})> preview() async => (
    tasks: (await _scan(_tasks)).length,
    receipts: (await _scan(_receipts)).length,
  );

  Future<void> apply() async {
    // Finish both cursor walks before deleting any cursor row.
    final taskIds = await _scan(_tasks);
    final receiptIds = await _scan(_receipts);
    if (!_started) {
      if (directory != null) _freeze();
      _started = true;
    }
    for (final (table, ids) in [(_receipts, receiptIds), (_tasks, taskIds)]) {
      for (final id in ids) {
        await read(table, id);
        await tables.deleteRow(databaseId: _db, tableId: table, rowId: id);
        await _requireAbsent(table, id);
      }
      _entries(table).clear();
      await _scan(table);
    }
    // Detect a late receipt inserted while the last tasks were being retired.
    await _scan(_receipts);
  }

  static File _file(Directory dir, String handle) {
    if (!_validId.hasMatch(handle) ||
        dir.resolveSymbolicLinksSync() != dir.path ||
        (dir.statSync().mode & 0x1ff) != 0x1c0)
      throw StateError('Private journal directory required');
    final file = File('${dir.path}/$handle.json');
    if (FileSystemEntity.isLinkSync(file.path))
      throw StateError('Linked journal');
    return file;
  }

  // The immutable snapshot precedes the first delete. It contains neither
  // session secrets nor task titles. Keep it for idempotent recovery.
  void _freeze() {
    final file = _file(directory!, handle);
    final text = jsonEncode({
      'version': 1,
      'handle': handle,
      'run': run,
      'actor': actor,
      'tasks': tasks,
      'receipts': receipts,
    });
    if (text.length > 1024 * 1024)
      throw StateError('Oversized cleanup journal');
    file.createSync(exclusive: true);
    file.writeAsStringSync(text, flush: true);
  }

  static _Retirement restore(TablesDB tables, Directory dir, String handle) {
    final file = _file(dir, handle);
    if (!file.existsSync() || file.lengthSync() > 1024 * 1024)
      throw StateError('Missing or oversized journal');
    final data = jsonDecode(file.readAsStringSync());
    if (data is! Map ||
        data.length != 6 ||
        data['version'] != 1 ||
        data['handle'] != handle ||
        data['run'] is! String ||
        !_validId.hasMatch(data['run'] as String) ||
        data['actor'] is! String ||
        !RegExp(r'^guest-[1-9][0-9]*$').hasMatch(data['actor'] as String)) {
      throw StateError('Invalid cleanup journal');
    }
    final plan = _Retirement(
      tables,
      data['run'] as String,
      data['actor'] as String,
      dir,
      handle,
    ).._started = true;
    for (final (name, entries) in [
      ('tasks', plan.tasks),
      ('receipts', plan.receipts),
    ]) {
      final rows = data[name];
      if (rows is! Map<String, dynamic>) throw StateError('Missing inventory');
      for (final e in rows.entries) {
        final sequence = e.value;
        if (!_validId.hasMatch(e.key) || sequence is! int || sequence < 1)
          throw StateError('Invalid allocation');
        entries[e.key] = sequence;
      }
    }
    if (!plan.tasks.keys.toSet().containsAll(plan.receipts.keys))
      throw StateError('Unmatched receipt');
    return plan;
  }
}
