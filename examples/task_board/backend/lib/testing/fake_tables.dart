import 'dart:convert';

import 'package:dart_appwrite/dart_appwrite.dart';
import '../tables_board.dart';

/// Small, deterministic TablesDB transport for the Task Board backend tests.
///
/// It implements the single-row routes and scoped list route used by this
/// example. Row payloads are keyed by `tableId/rowId` and keep Appwrite's flattened response
/// shape (metadata plus the row's data columns).
class FakeTables implements OfflineRows {
  final rows = <String, Map<String, dynamic>>{};
  int _sequence = 0;
  int listCalls = 0;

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

    if (method.name == 'get' && parts.length == 6) {
      listCalls++;
      return _listRows(tableId, params);
    }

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

  Response _listRows(String tableId, Map<String, dynamic> params) {
    if (params['total'] != true || params['queries'] is! List<String>) {
      throw UnsupportedError('Unsupported row list parameters');
    }
    final queries = (params['queries'] as List<String>)
        .map(jsonDecode)
        .toList();
    final (runId, ownerId, limit, cursor) = switch (queries) {
      [
        {'method': 'equal', 'attribute': 'runId', 'values': [String run]},
        {'method': 'equal', 'attribute': 'ownerId', 'values': [String owner]},
        {'method': 'orderAsc', 'attribute': r'$id'},
        {'method': 'limit', 'values': [int size]},
      ]
          when size > 0 && _validQueryShapes(queries) =>
        (run, owner, size, null),
      [
        {'method': 'equal', 'attribute': 'runId', 'values': [String run]},
        {'method': 'equal', 'attribute': 'ownerId', 'values': [String owner]},
        {'method': 'orderAsc', 'attribute': r'$id'},
        {'method': 'limit', 'values': [int size]},
        {'method': 'cursorAfter', 'values': [String after]},
      ]
          when size > 0 && _validQueryShapes(queries) =>
        (run, owner, size, after),
      _ => throw UnsupportedError('Unsupported row list queries'),
    };

    final matching =
        rows.entries
            .where(
              (entry) =>
                  entry.key.startsWith('$tableId/') &&
                  entry.value['runId'] == runId &&
                  entry.value['ownerId'] == ownerId,
            )
            .map((entry) => entry.value)
            .toList()
          ..sort(
            (a, b) => (a[r'$id'] as String).compareTo(b[r'$id'] as String),
          );
    final afterCursor = cursor == null
        ? matching
        : matching.where(
            (row) => (row[r'$id'] as String).compareTo(cursor) > 0,
          );
    return Response(
      data: {
        'total': matching.length,
        'rows': afterCursor.take(limit).map(Map<String, dynamic>.from).toList(),
      },
    );
  }

  static bool _validQueryShapes(List<dynamic> queries) => queries.every(
    (query) =>
        query is Map && query.length == (query['method'] == 'equal' ? 3 : 2),
  );

  Never _notFound() =>
      throw AppwriteException('Row not found', 404, 'row_not_found');

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Offline fake has no network client');
}
