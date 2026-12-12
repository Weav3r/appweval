import 'dart:math';
import 'package:dart_appwrite/dart_appwrite.dart';
import 'package:dart_appwrite/models.dart' as models;
import 'tasks.dart';

// Deliberately not a Client factory. Only the offline test transport implements
// this interface. A real privileged client must never be shipped to Flutter.
abstract interface class OfflineRows implements Client {}

String _id() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

// Server-side contract exercised through the real SDK with no HTTP transport.
class TablesBoard implements BoardBackend {
  TablesBoard(OfflineRows transport) : _tables = TablesDB(transport);
  final TablesDB _tables;
  final _account = Account(SyntheticGuests());
  final String runId = _id();

  @override
  Future<BoardSession> signIn() async {
    final session = await _account.createAnonymousSession();
    return _Session(_tables, runId, session.userId);
  }
}

class _Session implements BoardSession {
  _Session(this._tables, this._run, this.actor);
  final TablesDB _tables;
  final String _run;
  @override
  final String actor;
  static const _tasks = 'tasks',
      _receipts = 'completion_receipts',
      _db = 'todo';
  final _owned = <String, Task>{};
  final _confirmed = <String>{};
  bool _closing = false;
  bool _uncertain = false;
  Future<void> _tail = Future.value();

  // Serialize completion and cleanup. Once retirement begins no new job may
  // enqueue, even if deletion fails and needs to be retried.
  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final next = _tail.then((_) => operation());
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  List<String> get _acl => [Permission.read(Role.user(actor))];
  Map<String, String> get _scope => {'ownerId': actor, 'runId': _run};

  void _check(models.Row row, String table, String id) {
    if (row.$databaseId != _db ||
        row.$tableId != table ||
        row.$id != id ||
        row.data['runId'] != _run ||
        row.data['ownerId'] != actor ||
        row.$permissions.length != 1 ||
        row.$permissions.single != _acl.single ||
        (table == _receipts && row.data['taskId'] != id)) {
      throw StateError('Unverified task row');
    }
  }

  Future<models.Row> _read(String table, String id) async {
    final row = await _tables.getRow(
      databaseId: _db,
      tableId: table,
      rowId: id,
    );
    _check(row, table, id);
    return row;
  }

  @override
  List<Task> list() => List.unmodifiable(_owned.values);

  @override
  Future<Task> create(String input) async {
    if (_closing) throw StateError('Session ended');
    final title = taskTitle(input);
    return _enqueue(() async {
      if (_uncertain) throw StateError('Unresolved allocation');
      final id = _id();
      // A missing or inconsistent response cannot establish ownership. Do
      // not report an empty session as clean after an ambiguous write.
      _uncertain = true;
      final row = await _tables.createRow(
        databaseId: _db,
        tableId: _tasks,
        rowId: id,
        data: {..._scope, 'title': title, 'done': false},
        permissions: _acl,
      );
      _check(row, _tasks, id);
      final task = (id: id, title: title, owner: actor, done: false);
      _owned[id] = task;
      _uncertain = false;
      if (row.data['title'] != title || row.data['done'] != false)
        throw StateError('Task creation mismatch');
      return task;
    });
  }

  @override
  Future<void> complete(String id) async {
    if (_closing || !_owned.containsKey(id)) throw StateError('Task not found');
    return _enqueue(() async {
      if (_uncertain) throw StateError('Unresolved allocation');
      final row = await _read(_tasks, id);
      if (row.data['done'] == false) {
        final updated = await _tables.updateRow(
          databaseId: _db,
          tableId: _tasks,
          rowId: id,
          data: {'done': true},
        );
        _check(updated, _tasks, id);
      }
      final stored = await _read(_tasks, id);
      if (stored.data['done'] != true ||
          stored.data['title'] != _owned[id]!.title)
        throw StateError('Completion mismatch');
      // Receipt ID equals the task ID. A conflict alone is not proof that
      // this run already wrote the correct receipt.
      _uncertain = true;
      try {
        final receipt = await _tables.createRow(
          databaseId: _db,
          tableId: _receipts,
          rowId: id,
          data: {..._scope, 'taskId': id},
          permissions: _acl,
        );
        _check(receipt, _receipts, id);
        _confirmed.add(id);
      } on AppwriteException catch (e) {
        if (e.code != 409 || !_confirmed.contains(id)) rethrow;
      }
      _uncertain = false;
      await _read(_receipts, id);
      _owned[id] = (id: id, title: _owned[id]!.title, owner: actor, done: true);
    });
  }

  Future<void> _remove(String table, String id) async {
    await _read(table, id);
    await _tables.deleteRow(databaseId: _db, tableId: table, rowId: id);
    try {
      await _read(table, id);
    } on AppwriteException catch (e) {
      if (e.code == 404 && e.type == 'row_not_found') return;
      rethrow;
    }
    throw StateError('Row remains after cleanup');
  }

  @override
  Future<void> close() {
    _closing = true;
    return _enqueue(() async {
      if (_uncertain) throw StateError('Unresolved allocation');
      // Preflight the whole set before deleting even the first receipt.
      for (final id in _owned.keys) {
        await _read(_tasks, id);
      }
      for (final id in _confirmed) {
        await _read(_receipts, id);
      }
      for (final id in _confirmed.toList()) {
        await _remove(_receipts, id);
        _confirmed.remove(id);
      }
      for (final id in _owned.keys.toList()) {
        await _remove(_tasks, id);
        _owned.remove(id);
      }
    });
  }
}
