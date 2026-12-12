import 'dart:async';
import 'dart:convert';
import 'dart:io';

// Only the opt-in appwlocal visibility build uses this transport. There is no
// session, cookie jar, API key, configurable host, redirect or write method.
const _project = 'appweval-todo';
const _host = 'appw.appexpanse.space';

Future<bool> checkPublicVisibility() async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    return await verifyVisibility((uri, project) async {
      final req = await client.getUrl(uri);
      req.followRedirects = false;
      req.headers.set('X-Appwrite-Project', project);
      final res = await req.close();
      if (res.statusCode != 200 ||
          res.headers.contentType?.mimeType != 'application/json') {
        throw const FormatException('Unexpected Appwrite response');
      }
      final bytes = <int>[];
      await for (final part in res) {
        if (bytes.length + part.length > 4096)
          throw const FormatException('Oversized Appwrite response');
        bytes.addAll(part);
      }
      return jsonDecode(utf8.decode(bytes));
    }).timeout(const Duration(seconds: 10));
  } on Exception {
    // Never forward the upstream body, headers, exception or a row identifier.
    return false;
  } finally {
    client.close(force: true);
  }
}

Future<bool> verifyVisibility(Future<Object?> Function(Uri, String) get) async {
  for (final table in ['tasks', 'completion_receipts']) {
    final uri = Uri.https(_host, '/v1/tablesdb/todo/tables/$table/rows', {
      'queries[0]': jsonEncode({
        'method': 'limit',
        'values': [1],
      }),
      'queries[1]': jsonEncode({
        'method': 'select',
        'values': [r'$id'],
      }),
    });
    final page = await get(uri, _project);
    if (page is! Map ||
        page['total'] != 0 ||
        page['rows'] is! List ||
        (page['rows'] as List).isNotEmpty)
      return false;
  }
  return true;
}
