import 'package:dart_appwrite/dart_appwrite.dart';
import '../tables_board.dart';

/// Small, deterministic TablesDB transport for the Task Board backend tests.
///
/// It implements only the four single-row routes used by this example. Row
/// payloads are keyed by `tableId/rowId` and keep Appwrite's flattened response
/// shape (metadata plus the row's data columns).
class FakeTables implements OfflineRows {
  final rows = <String, Map<String, dynamic>>{};
  int _sequence = 0;

  @override
  Future<Response> call(
    Enum method, {
    String path = '',
    Map<String, String> headers = const {},
    Map<String, dynamic> params = const {},
    Object? responseType,
  }) async {
    final parts = path.split('/');
    if ((parts.length != 6 && parts.length != 7) ||
        parts[1] != 'tablesdb' ||
        parts[3] != 'tables' ||
        parts[5] != 'rows' ||
        parts[2] != 'todo' ||
        !const {'tasks', 'completion_receipts'}.contains(parts[4])) {
      throw UnsupportedError('Unsupported TablesDB route: $path');
    }

    final tableId = parts[4];
    final data = params['data'];

    if (method.name == 'post' && parts.length == 6) {
      final id = params['rowId'];
      if (id is! String || id.isEmpty || data is! Map) {
        throw UnsupportedError('Invalid row creation request');
      }
      final createKey = '$tableId/$id';
      if (rows.containsKey(createKey)) {
        throw AppwriteException(
          'Row already exists',
          409,
          'row_already_exists',
        );
      }
      if (tableId == 'completion_receipts' &&
          rows.entries.any(
            (entry) =>
                entry.key.startsWith('completion_receipts/') &&
                entry.value['taskId'] == data['taskId'],
          )) {
        throw AppwriteException(
          'Row already exists',
          409,
          'row_already_exists',
        );
      }
      final permissionValue = params['permissions'];
      final now = DateTime.now().toUtc().toIso8601String();
      final row = <String, dynamic>{
        r'$id': id,
        r'$sequence': ++_sequence,
        r'$tableId': tableId,
        r'$databaseId': 'todo',
        r'$createdAt': now,
        r'$updatedAt': now,
        r'$permissions': List<String>.from(
          permissionValue is List ? permissionValue : const <String>[],
        ),
        ...Map<String, dynamic>.from(data),
      };
      rows[createKey] = row;
      return Response(data: Map<String, dynamic>.from(row));
    }

    if (parts.length != 7)
      throw UnsupportedError('Unsupported TablesDB route: $path');
    final rowId = parts[6];
    final key = '$tableId/$rowId';
    final existing = rows[key];

    if (method.name == 'get') {
      if (existing == null) _notFound();
      return Response(data: Map<String, dynamic>.from(existing));
    }
    if (method.name == 'patch') {
      if (existing == null) _notFound();
      if (tableId != 'tasks' ||
          data is! Map ||
          data.length != 1 ||
          data['done'] != true) {
        throw UnsupportedError('Only task completion is supported');
      }
      final updated = <String, dynamic>{
        ...existing,
        'done': true,
        r'$updatedAt': DateTime.now().toUtc().toIso8601String(),
      };
      rows[key] = updated;
      return Response(data: Map<String, dynamic>.from(updated));
    }
    if (method.name == 'delete') {
      if (existing == null) _notFound();
      rows.remove(key);
      return Response(data: <String, dynamic>{});
    }
    throw UnsupportedError('Unsupported TablesDB method: ${method.name}');
  }

  Never _notFound() =>
      throw AppwriteException('Row not found', 404, 'row_not_found');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Offline fake has no network client');
}
