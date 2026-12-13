import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dart_appwrite/dart_appwrite.dart';
import 'package:dart_appwrite/models.dart' as models;
import 'tasks.dart';

part 'retirement.dart';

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

List<String> _ownerPermissions(String table, String actor) {
  final user = Role.user(actor);
  return [
    Permission.read(user),
    if (table == _tasks) ...[Permission.update(user), Permission.delete(user)],
  ];
}

// Server-side contract exercised through the real SDK with no HTTP transport.
class TablesBoard implements BoardBackend {
  TablesBoard(
    OfflineRows transport, {
    this.journalDirectory,
    DateTime Function()? clock,
  }) : _tables = TablesDB(transport),
       _now = clock ?? DateTime.now;
  static const guestLifetime = Duration(minutes: 10);
  final DateTime Function() _now;
  final Directory? journalDirectory;
  final TablesDB _tables;
  final _account = Account(SyntheticGuests());
  final String runId = _id();

  @override
  Future<TablesSession> signIn() async {
    final session = await _account.createAnonymousSession();
    return TablesSession._(
      _tables,
      runId,
      session.userId,
      journalDirectory,
      _now,
    );
  }

  // Recovery can only fence and retire an offline session, never
  // sign in as its actor, allocate more rows or supply a different target.
  static Future<void> recover(
    OfflineRows transport,
    Directory directory,
    String handle,
  ) => _Retirement.locked(
    directory,
    handle,
    () => _Retirement.restore(TablesDB(transport), directory, handle).apply(),
  );
}

class TablesSession implements BoardSession {
  TablesSession._(
    this._tables,
    this._run,
    this.actor,
    this._directory,
    this._now,
  ) : _expires = _now().add(TablesBoard.guestLifetime);
  final DateTime Function() _now;
  final DateTime _expires;
  bool _expired = false;

  // Once expired, clock rollback cannot revive the synthetic guest. The
  // evaluator can still verify and retire its recorded allocations.
  bool get _validTime {
    if (!_now().isBefore(_expires)) _expired = true;
    return !_expired;
  }

  bool get _active => !_closing && _validTime;

  void _checkJob() {
    _retirement.checkOpen();
    if (!_validTime) throw StateError('Session expired');
    if (_uncertain) throw StateError('Unresolved allocation');
  }

  final Directory? _directory;
  final String cleanupHandle = _id();
  late final _retirement = _Retirement(
    _tables,
    _run,
    actor,
    _directory,
    cleanupHandle,
  );
  final TablesDB _tables;
  final String _run;
  @override
  final String actor;
  final _owned = <String, Task>{};
  bool _closing = false;
  bool _uncertain = false;
  Future<void> _tail = Future.value();

  // Serialize completion and cleanup. Once retirement begins no new job may
  // enqueue, even if deletion fails and needs to be retried.
  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final next = _tail.then(
      (_) => _Retirement.locked(_directory, cleanupHandle, operation),
    );
    _tail = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Map<String, String> get _scope => {'ownerId': actor, 'runId': _run};

  Future<models.Row> _read(String table, String id) =>
      _retirement.read(table, id);

  @override
  List<Task> list() => _active ? List.unmodifiable(_owned.values) : const [];

  @override
  Future<Task> create(String input) async {
    if (!_active) throw StateError('Session ended');
    final title = taskTitle(input);
    return _enqueue(() async {
      _checkJob();
      final id = _id();
      // A missing or inconsistent response cannot establish ownership. Do
      // not report an empty session as clean after an ambiguous write.
      _uncertain = true;
      _retirement.intent(_tasks, id);
      final row = await _tables.createRow(
        databaseId: _db,
        tableId: _tasks,
        rowId: id,
        data: {..._scope, 'title': title, 'done': false},
        permissions: _ownerPermissions(_tasks, actor),
      );
      _retirement.record(row, _tasks, id);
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
    if (!_active || !_owned.containsKey(id)) throw StateError('Task not found');
    return _enqueue(() async {
      _checkJob();
      final row = await _read(_tasks, id);
      if (row.data['done'] == false) {
        final updated = await _tables.updateRow(
          databaseId: _db,
          tableId: _tasks,
          rowId: id,
          data: {'done': true},
        );
        _retirement.check(updated, _tasks, id);
      }
      final stored = await _read(_tasks, id);
      if (stored.data['done'] != true ||
          stored.data['title'] != _owned[id]!.title)
        throw StateError('Completion mismatch');
      // Receipt ID equals the task ID. A conflict alone is not proof that
      // this run already wrote the correct receipt.
      if (!_retirement.receipts.containsKey(id)) {
        _uncertain = true;
        _retirement.intent(_receipts, id);
        final receipt = await _tables.createRow(
          databaseId: _db,
          tableId: _receipts,
          rowId: id,
          data: {..._scope, 'taskId': id},
          permissions: _ownerPermissions(_receipts, actor),
        );
        _retirement.record(receipt, _receipts, id);
        _uncertain = false;
      }
      await _read(_receipts, id);
      _owned[id] = (id: id, title: _owned[id]!.title, owner: actor, done: true);
    });
  }

  Future<({int tasks, int receipts})> previewCleanup() => _enqueue(() async {
    if (_uncertain) throw StateError('Unresolved allocation');
    return _retirement.preview();
  });

  @override
  Future<void> close() {
    _closing = true;
    return _enqueue(() async {
      if (_uncertain) throw StateError('Unresolved allocation');
      await _retirement.apply();
      _owned.clear();
    });
  }
}
