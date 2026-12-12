import 'dart:async';
import 'package:dart_appwrite/dart_appwrite.dart';

part 'worker.dart';

abstract interface class BoardBackend {
  Future<BoardSession> signIn();
}

abstract interface class BoardSession {
  String get actor;
  List<Task> list();
  FutureOr<Task> create(String input);
  Future<void> complete(String id);
  FutureOr<void> close();
}

String taskTitle(String input) {
  final title = input.trim();
  if (title.isEmpty || title.length > 80) {
    throw const FormatException('Enter a task of 1 to 80 characters.');
  }
  return title;
}

// A run owns its own backend. There is deliberately no network-capable client.
class TaskBackend implements BoardBackend {
  final _auth = SyntheticGuests();
  final _tasks = <String, Task>{};
  final _receipts = <String, String>{};
  int _next = 0;

  Future<TaskSession> signIn() async {
    final session = await Account(_auth).createAnonymousSession();
    return TaskSession._(this, session.userId);
  }

  // Independent test probe, not a route exposed to the application user.
  List<Task> get storedTasks => List.unmodifiable(_tasks.values);
  int get receiptCount => _receipts.length;

  ({int tasks, int receipts}) inspect(String owner) => (
    tasks: _tasks.values.where((row) => row.owner == owner).length,
    receipts: _receipts.values.where((id) => id == owner).length,
  );
}

typedef Task = ({String id, String title, String owner, bool done});

// The session supplies the actor. Task submissions cannot set their own owner.
class TaskSession implements BoardSession {
  TaskSession._(this._db, this.actor);
  final TaskBackend _db;
  final String actor;
  bool _closed = false;

  void _requireSession() {
    if (_closed) throw StateError('Session ended');
  }

  List<Task> list() {
    _requireSession();
    return _db._tasks.values.where((row) => row.owner == actor).toList();
  }

  Task create(String input) {
    _requireSession();
    final title = taskTitle(input);
    final task = (
      id: '${++_db._next}',
      title: title,
      owner: actor,
      done: false,
    );
    _db._tasks[task.id] = task;
    return task;
  }

  Future<void> complete(String id) async {
    _requireSession();
    final task = _db._tasks[id];
    if (task == null || task.owner != actor) throw StateError('Task not found');
    _db._tasks[id] = (id: id, title: task.title, owner: actor, done: true);
    await _recordCompletion(_db, id);
  }

  void close() {
    _closed = true;
    _db._receipts.removeWhere((_, owner) => owner == actor);
    _db._tasks.removeWhere((_, task) => task.owner == actor);
  }
}

// Exercise the SDK's request and session decoding without account credentials.
class SyntheticGuests implements Client {
  int _next = 0;

  @override
  Future<Response> call(
    Enum method, {
    String path = '',
    Map<String, String> headers = const {},
    Map<String, dynamic> params = const {},
    Object? responseType,
  }) async {
    if (method.name != 'post' ||
        path != '/account/sessions/anonymous' ||
        params.isNotEmpty) {
      throw UnsupportedError('Only synthetic anonymous sessions are supported');
    }
    final id = ++_next;
    return Response(
      data: <String, dynamic>{
        r'$id': 'session-$id',
        'userId': 'guest-$id',
        'provider': 'anonymous',
        'current': true,
      },
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Offline transport');
}
