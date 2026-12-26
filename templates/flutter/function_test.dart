import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'journey_actions.dart';
import 'journey_function.dart';
import 'journey_stages.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('only the synthetic function is reachable through the override', (
    tester,
  ) async {
    final ui = JourneyActions(tester);
    var calls = 0;
    JourneyFunction? function;
    await runJourney(
      prerequisites: {
        'isolated': () async {
          function = await JourneyFunction.start((input) {
            calls++;
            if (input is! Map || input['action'] != 'check') {
              return (status: 400, body: null);
            }
            return (status: 200, body: {'ready': true});
          });
          expect(function!.endpoint.host, '127.0.0.1');
        },
      },
      body: () async {
        await tester.pumpWidget(functionScreen(function!.invoke));
        await ui.tap(find.text('Check'));
        await ui.waitFor(find.text('Ready'));
      },
      assertions: {
        'invoked': () => expect(calls, 1),
        'management-blocked': () async {
          final client = HttpClient()..findProxy = (_) => 'DIRECT';
          try {
            for (final (method, path, header) in <(String, String, String?)>[
              ('GET', '/api/state', null),
              ('POST', '/api/start', null),
              ('POST', '/api/invoke', null),
              ('GET', '/invoke', null),
              ('POST', '/invoke?extra=1', null),
              ('POST', '/invoke', 'Authorization'),
              ('POST', '/invoke', 'Cookie'),
              ('POST', '/invoke', 'X-Appwrite-Project'),
            ]) {
              final request = await client.openUrl(
                method,
                function!.endpoint.resolve(path),
              );
              request.followRedirects = false;
              if (header != null) request.headers.set(header, 'synthetic');
              if (method == 'POST') {
                request.headers.contentType = ContentType.json;
                request.contentLength = 2;
                request.write('{}');
              }
              final response = await request.close();
              await response.drain<void>();
              expect(
                response.statusCode,
                header == null ? HttpStatus.notFound : HttpStatus.badRequest,
              );
            }
          } finally {
            client.close(force: true);
          }
          expect(calls, 1);
        },
      },
      teardown: {
        'close': () async {
          final endpoint = function;
          if (endpoint == null) return;
          await endpoint.close();
          await expectLater(endpoint.invoke(null), throwsStateError);
        },
      },
    );
  });

  testWidgets('synthetic failures do not redirect or retry', (tester) async {
    var calls = 0;
    final endpoint = await JourneyFunction.start((input) {
      calls++;
      if (input == 'deny') return (status: 403, body: null);
      if (input == 'redirect') return (status: 307, body: null);
      if (input == 'large') return (status: 200, body: 'x' * 65536);
      throw StateError('synthetic handler error');
    });
    try {
      expect((await endpoint.invoke('deny')).status, 403);
      await expectLater(endpoint.invoke('x' * 65536), throwsArgumentError);
      for (final input in ['redirect', 'large', 'error']) {
        await expectLater(endpoint.invoke(input), throwsStateError);
      }
      expect(calls, 4);
    } finally {
      await endpoint.close();
    }
  });
}

// In a consumer, inject the callback through the existing test entry point.
Widget functionScreen(Future<JourneyReply> Function(Object?) invoke) {
  var label = 'Check';
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: StatefulBuilder(
          builder: (context, update) => TextButton(
            onPressed: label == 'Check' || label == 'Failed'
                ? () async {
                    update(() => label = 'Pending');
                    final reply = await invoke({'action': 'check'});
                    final data = reply.body;
                    final ready =
                        reply.status == 200 &&
                        data is Map &&
                        data['ready'] == true;
                    update(() => label = ready ? 'Ready' : 'Failed');
                  }
                : null,
            child: Text(label),
          ),
        ),
      ),
    ),
  );
}
