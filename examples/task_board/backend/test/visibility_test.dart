import 'dart:convert';
import 'package:task_backend/read_probe.dart' as probe;
import 'package:task_backend/visibility.dart';
import 'package:test/test.dart';

void main() {
  test(
    'public check only requests IDs from the two approved Todo tables',
    () async {
      final paths = <String>[];
      final result = await verifyVisibility((uri, project) async {
        expect(project, 'appweval-todo');
        expect(uri.origin, 'https://appw.appexpanse.space');
        paths.add(uri.path);
        expect(uri.queryParameters.values.map(jsonDecode), [
          {
            'method': 'limit',
            'values': [1],
          },
          {
            'method': 'select',
            'values': [r'$id'],
          },
        ]);
        return {'total': 0, 'rows': []};
      });
      expect(result, isTrue);
      expect(paths, [
        '/v1/tablesdb/todo/tables/tasks/rows',
        '/v1/tablesdb/todo/tables/completion_receipts/rows',
      ]);
    },
  );

  test('missing, malformed and nonempty pages never pass', () async {
    for (final invalid in [
      null,
      {},
      {'rows': []},
      {'total': 0},
      {'total': 1, 'rows': []},
      {
        'total': 0,
        'rows': [{}],
      },
    ]) {
      for (final failedPage in [1, 2]) {
        var count = 0;
        expect(
          await verifyVisibility(
            (_, _) async =>
                ++count == failedPage ? invalid : {'total': 0, 'rows': []},
          ),
          isFalse,
        );
        expect(count, failedPage);
      }
    }
  });

  test(
    'visibility route rejects GET and target overrides before networking',
    () async {
      for (final method in ['GET', 'POST']) {
        final result = await probe.main((
          req: (
            path: '/public-visibility',
            method: method,
            bodyText: method == 'GET'
                ? 'check-appweval-todo'
                : '{"project":"other"}',
          ),
          res: (json: (Map body, int status) => status),
        ));
        expect(result, 400);
      }
    },
  );
}
