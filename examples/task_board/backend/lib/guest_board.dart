import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dart_appwrite/dart_appwrite.dart';
import 'package:dart_appwrite/models.dart' as models;
import 'tasks.dart';

// Normal guest operations only. No keys, console profile, disk cookies or admin
// mode. The real SDK builds and decodes requests; this transport keeps each
// guest's cookies in memory and refuses redirects and unexpected routes.
class GuestTransport implements Client {
  GuestTransport();
  static const endpoint = 'https://appw.appexpanse.space/v1';
  static const project = 'appweval-todo';
  final _http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  final _cookies = <String, Cookie>{};
  bool _closed = false;

  @override
  Future<Response> call(
    Enum method, {
    String path = '',
    Map<String, String> headers = const {},
    Map<String, dynamic> params = const {},
    Object? responseType,
  }) async {
    if (_closed ||
        !RegExp(
          r'^/(account(?:/sessions(?:/anonymous|/current)?)?|tablesdb/todo/tables/(tasks|completion_receipts)/rows(?:/[a-zA-Z0-9_.-]{1,36})?)$',
        ).hasMatch(path)) {
      throw StateError('Guest route unavailable');
    }
    final query = <String, String>{};
    if (method.name == 'get') {
      for (final entry in params.entries) {
        if (entry.value == null) continue;
        final value = entry.value;
        if (value is List) {
          for (var i = 0; i < value.length; i++) {
            query['${entry.key}[$i]'] = '${value[i]}';
          }
        } else {
          query[entry.key] = '$value';
        }
      }
    }
    final uri = Uri.parse(
      '$endpoint$path',
    ).replace(queryParameters: query.isEmpty ? null : query);
    final request = await _http
        .openUrl(method.name.toUpperCase(), uri)
        .timeout(const Duration(seconds: 20));
    request.followRedirects = false;
    request.headers.set('X-Appwrite-Project', project);
    request.headers.set('X-Appwrite-Response-Format', '1.8.0');
    request.headers.contentType = ContentType.json;
    request.cookies.addAll(_cookies.values);
    if (method.name != 'get') request.write(jsonEncode(params));
    final response = await request.close().timeout(const Duration(seconds: 20));
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      bytes.addAll(chunk);
      if (bytes.length > 1048576) throw StateError('Guest response too large');
    }
    if (response.statusCode >= 300) {
      throw AppwriteException('Guest request refused', response.statusCode);
    }
    for (final cookie in response.cookies) {
      _cookies[cookie.name] = cookie;
    }
    return Response(
      data: bytes.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(utf8.decode(bytes)),
    );
  }

  void close() {
    _closed = true;
    _cookies.clear();
    _http.close(force: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Guest SDK operation unavailable');
}

String _randomId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class GuestBoard implements BoardBackend {
  GuestBoard({
    required this.runId,
    this.onActor,
    this.onAllocation,
    GuestTransport Function()? transportFactory,
  }) : _transportFactory = transportFactory ?? GuestTransport.new;
  final GuestTransport Function() _transportFactory;
  final String runId;
  final void Function(String)? onActor;
  final void Function(String, String)? onAllocation;
  @override
  Future<GuestSession> signIn() async {
    if (!RegExp(r'^fx-[0-9a-f]{32}$').hasMatch(runId))
      throw StateError('Invalid guest run');
    final transport = _transportFactory();
    final auth = Account(transport);
    try {
      final session = await auth.createAnonymousSession();
      onActor?.call(session.userId);
      final account = await auth.get();
      if (account.$id != session.userId || session.provider != 'anonymous') {
        throw StateError('Guest identity mismatch');
      }
      return GuestSession._(transport, runId, account.$id, onAllocation);
    } catch (_) {
      try {
        await auth.deleteSession(sessionId: 'current');
      } finally {
        transport.close();
      }
      rethrow;
    }
  }
}

class GuestSession implements BoardSession {
  GuestSession._(this.transport, this.runId, this.actor, this.onAllocation)
    : tables = TablesDB(transport);
  final GuestTransport transport;
  final TablesDB tables;
  final String runId;
  @override
  final String actor;
  final void Function(String, String)? onAllocation;
  final _rows = <String, models.Row>{};
  bool _closed = false, _closing = false;
  Future<void> _queue = Future.value();
  final _uncertain = <String>{};
  List<String> get _acl => [
    for (final op in ['read', 'update', 'delete']) '$op("user:$actor")',
  ];
  Future<T> _serial<T>(Future<T> Function() body) {
    if (_closed || _closing) throw StateError('Guest session ended');
    final next = _queue.then((_) => body());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  void _check(models.Row row) {
    if (row.$databaseId != 'todo' ||
        row.$tableId != 'tasks' ||
        row.data['runId'] != runId ||
        row.data['ownerId'] != actor ||
        row.$permissions.length != 3 ||
        !_acl.every(row.$permissions.contains))
      throw StateError('Guest row ownership mismatch');
    final saved = _rows[row.$id];
    if (saved != null &&
        (saved.$sequence != row.$sequence ||
            saved.$createdAt != row.$createdAt))
      throw StateError('Guest row replaced');
  }

  @override
  List<Task> list() => [
    for (final r in _rows.values)
      (
        id: r.$id,
        title: r.data['title'] as String,
        owner: actor,
        done: r.data['done'] as bool,
      ),
  ];
  @override
  Future<Task> create(String input) => _serial(() async {
    final title = taskTitle(input), id = _randomId();
    _uncertain.add(id);
    onAllocation?.call(actor, id);
    final row = await tables.createRow(
      databaseId: 'todo',
      tableId: 'tasks',
      rowId: id,
      data: {'runId': runId, 'ownerId': actor, 'title': title, 'done': false},
      permissions: _acl,
    );
    if (row.$id != id ||
        row.data['title'] != title ||
        row.data['done'] != false)
      throw StateError('Unexpected task');
    _check(row);
    _rows[id] = row;
    _uncertain.remove(id);
    return list().firstWhere((t) => t.id == id);
  });
  Future<void> refresh() => _serial(() async {
    final rows = <String, models.Row>{};
    String? cursor;
    do {
      final page = await tables.listRows(
        databaseId: 'todo',
        tableId: 'tasks',
        total: true,
        queries: [
          Query.equal('runId', [runId]),
          Query.equal('ownerId', [actor]),
          Query.orderAsc(r'$id'),
          Query.limit(25),
          if (cursor != null) Query.cursorAfter(cursor),
        ],
      );
      for (final row in page.rows) {
        if (!_rows.containsKey(row.$id)) throw StateError('Untracked task');
        _check(row);
        if (rows.containsKey(row.$id)) throw StateError('Stalled guest cursor');
        rows[row.$id] = row;
      }
      if (page.rows.length < 25) break;
      cursor = page.rows.last.$id;
    } while (true);
    if (_uncertain.isNotEmpty) throw StateError('Uncertain guest allocation');
    if (rows.length != _rows.length) throw StateError('Missing task');
    _rows
      ..clear()
      ..addAll(rows);
  });
  @override
  Future<void> complete(String id) => _serial(() async {
    if (!_rows.containsKey(id)) throw StateError('Task not owned');
    final row = await tables.getRow(
      databaseId: 'todo',
      tableId: 'tasks',
      rowId: id,
    );
    if (row.$id != id) throw StateError('Unexpected task');
    _check(row);
    if (row.data['done'] != true) {
      final updated = await tables.updateRow(
        databaseId: 'todo',
        tableId: 'tasks',
        rowId: id,
        data: {'done': true},
      );
      if (updated.$id != id || updated.data['done'] != true)
        throw StateError('Completion not confirmed');
      _check(updated);
      _rows[id] = updated;
    } else {
      _rows[id] = row;
    }
    // Completion is not a receipt. Only a trusted server may issue one.
  });
  Future<bool> hasReceipt(String id) => _serial(() async {
    if (!_rows.containsKey(id)) throw StateError('Unknown task');
    final page = await tables.listRows(
      databaseId: 'todo',
      tableId: 'completion_receipts',
      queries: [
        Query.equal('taskId', [id]),
      ],
      total: true,
    );
    if (page.total == 0 && page.rows.isEmpty) return false;
    final row = page.rows.single;
    if (page.total != 1 ||
        row.$id != id ||
        row.$databaseId != 'todo' ||
        row.$tableId != 'completion_receipts' ||
        row.data['ownerId'] != actor ||
        row.data['runId'] != runId ||
        row.data['taskId'] != id ||
        row.$permissions.single != 'read("user:$actor")')
      throw StateError('Unexpected receipt');
    return true;
  });

  Future<void>? _retirement;
  @override
  Future<void> close() =>
      _retirement ??= _retire().whenComplete(() => _retirement = null);
  Future<void> _retire() async {
    if (_closed) return;
    _closing = true;
    await _queue;
    if (_uncertain.isNotEmpty)
      throw StateError(
        'Uncertain guest allocation; operator recovery required',
      );
    for (final entry in _rows.entries.toList()) {
      final row = await tables.getRow(
        databaseId: 'todo',
        tableId: 'tasks',
        rowId: entry.key,
      );
      if (row.$id != entry.key) throw StateError('Unexpected task');
      _check(row);
      await tables.deleteRow(
        databaseId: 'todo',
        tableId: 'tasks',
        rowId: entry.key,
      );
      _rows.remove(entry.key);
    }
    await Account(transport).deleteSession(sessionId: 'current');
    transport.close();
    _closed = true;
  }
}
