import 'dart:convert';
import 'dart:io';

const project = 'appweval-todo';
const legacy = 'databases.todo.collections.tasks.documents.';
const tables = 'tablesdb.todo.tables.tasks.rows.';
final _id = RegExp(r'^[a-f0-9]{32}$');
final _user = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,35}$');

// Only accept an actual update event. The receipt attests to a persisted
// completed row with an exclusive user ACL, not the truth of its title.
Future<dynamic> main(dynamic context) async {
  final headers = context.req.headers;
  final env = Platform.environment;
  final rawEvent = headers['x-appwrite-event'];
  final event = rawEvent is String ? rawEvent.toLowerCase() : '';
  final key = headers['x-appwrite-key'];
  final endpoint = Uri.tryParse(env['APPWRITE_FUNCTION_API_ENDPOINT'] ?? '');
  if (env['APPWRITE_FUNCTION_PROJECT_ID'] != project ||
      env['APPWRITE_FUNCTION_ID'] != 'todo-completion' ||
      headers['x-appwrite-trigger'] != 'event') {
    return context.res.json({'result': 'invalid trigger'}, 400);
  }
  const prefixes = [legacy, tables, 'databases.todo.tables.tasks.rows.'];
  if (!prefixes.any(event.startsWith)) {
    return context.res.json(
        {'result': 'invalid event'},
        event.isEmpty
            ? 428
            : event.contains('todo')
                ? 406
                : 409);
  }
  if (key is! String ||
      key.isEmpty ||
      endpoint == null ||
      !['https', 'http'].contains(endpoint.scheme) ||
      endpoint.host.isEmpty ||
      endpoint.path != '/v1' ||
      endpoint.hasQuery ||
      endpoint.hasFragment ||
      endpoint.userInfo.isNotEmpty) {
    return context.res.json({'result': 'invalid runtime'}, 503);
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
  try {
    final body = context.req.bodyJson;
    final id = body[r'$id'];
    if (id is! String ||
        !_id.hasMatch(id) ||
        !prefixes.any((prefix) => event == '$prefix$id.update') ||
        body['done'] != true) {
      return context.res.json({'result': 'ignored'});
    }
    Future<Map?> readOrCreate(String table, [Map? create]) async {
      final path = '/v1/tablesdb/todo/tables/$table/rows';
      final request = await client.openUrl(create == null ? 'GET' : 'POST',
          endpoint.replace(path: create == null ? '$path/$id' : path));
      request.followRedirects = false;
      request.headers.set('X-Appwrite-Project', project);
      request.headers.set('X-Appwrite-Key', key);
      request.headers.contentType = ContentType.json;
      if (create != null) request.write(jsonEncode(create));
      final response = await request.close();
      final text = await utf8.decoder.bind(response).join();
      if (create == null && response.statusCode == 404) return null;
      if (create != null && response.statusCode == 409)
        return readOrCreate(table);
      if (response.statusCode != (create == null ? 200 : 201))
        throw StateError('Storage refused');
      return jsonDecode(text) as Map;
    }

    final task = await readOrCreate('tasks');
    if (task == null) return context.res.json({'result': 'retired'});
    final data = receiptFor(task, body, headers['x-appwrite-user-id']);
    if (data == null) {
      final actor = headers['x-appwrite-user-id'];
      final status = actor == null || actor == ''
          ? 401
          : actor != task['ownerId']
              ? 403
              : body[r'$sequence'] == null
                  ? 412
                  : 422;
      return context.res.json({'result': 'rejected'}, status);
    }
    final read = 'read("user:${data['ownerId']}")';
    final receipt = await readOrCreate('completion_receipts', {
      'rowId': id,
      'data': data,
      'permissions': [read]
    });
    if (receipt == null ||
        receipt[r'$id'] != id ||
        receipt[r'$databaseId'] != 'todo' ||
        receipt[r'$tableId'] != 'completion_receipts' ||
        receipt[r'$permissions'].single != read ||
        !data.entries.every((e) => receipt[e.key] == e.value)) {
      throw StateError('Unexpected receipt');
    }
    return context.res.json({'result': 'confirmed'});
  } catch (_) {
    return context.res.json({'result': 'unconfirmed'}, 500);
  } finally {
    client.close(force: true);
  }
}

Map<String, String>? receiptFor(Map task, Map event, Object? actor) {
  final id = task[r'$id'],
      run = task['runId'],
      owner = task['ownerId'],
      acl = task[r'$permissions'];
  if (id is! String ||
      !_id.hasMatch(id) ||
      run is! String ||
      !RegExp(r'^fx-[a-f0-9]{32}$').hasMatch(run) ||
      owner is! String ||
      !_user.hasMatch(owner) ||
      task[r'$databaseId'] != 'todo' ||
      task[r'$tableId'] != 'tasks' ||
      task['done'] != true ||
      task[r'$sequence'] == null ||
      actor != owner ||
      acl is! List ||
      acl.length != 3 ||
      !['read', 'update', 'delete']
          .every((op) => acl.contains('$op("user:$owner")')) ||
      task[r'$sequence'].toString() != event[r'$sequence'].toString() ||
      ![r'$id', 'ownerId', 'runId', 'done'].every((k) => task[k] == event[k]))
    return null;
  return {'taskId': id, 'ownerId': owner, 'runId': run};
}
