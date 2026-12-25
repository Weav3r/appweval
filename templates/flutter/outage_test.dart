import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'journey_actions.dart';
import 'journey_stages.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('an outage requires a single explicit retry', (tester) async {
    final ui = JourneyActions(tester);
    final address = InternetAddress.loopbackIPv4;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..findProxy = (_) => 'DIRECT';
    final release = Completer<void>();
    HttpServer? server;
    late int port;
    var attempts = 0, requests = 0;
    var status = 'Load';
    const button = Key('load');

    Future<void> load(StateSetter update) async {
      if (status == 'Pending') return;
      update(() => status = 'Pending');
      attempts++;
      try {
        final request = await client.getUrl(Uri.http('127.0.0.1:$port', '/'));
        final response = await request.close();
        await response.drain<void>();
        if (response.statusCode != HttpStatus.noContent)
          throw StateError('Unexpected response');
        update(() => status = 'Ready');
      } on SocketException {
        update(() => status = 'Retry');
      }
    }

    await runJourney(
      prerequisites: {
        'offline': () async {
          // Reserve a port in the private namespace, then remove the listener.
          final probe = await ServerSocket.bind(address, 0);
          port = probe.port;
          await probe.close();
        },
      },
      body: () async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: StatefulBuilder(
                  builder: (context, update) => TextButton(
                    key: button,
                    onPressed: status == 'Pending' ? null : () => load(update),
                    child: Text(status),
                  ),
                ),
              ),
            ),
          ),
        );
        await ui.tap(find.byKey(button));
        await ui.waitFor(find.text('Retry'));
        expect(attempts, 1);
        server = await HttpServer.bind(address, port);
        server!.listen((request) async {
          requests++;
          await release.future;
          request.response.statusCode = HttpStatus.noContent;
          await request.response.close();
        });
        await tester.pump();
        expect(attempts, 1);
        expect(requests, 0);
        await ui.tap(find.byKey(button));
        await ui.waitUntil(() => requests == 1);
        expect(tester.widget<TextButton>(find.byKey(button)).onPressed, isNull);
        // Tap the disabled control while the first response is still held.
        await tester.tapAt(tester.getCenter(find.byKey(button)));
        await tester.pump();
        expect(attempts, 2);
        release.complete();
      },
      assertions: {
        'recovered': () async {
          await ui.waitFor(find.text('Ready'));
          await ui.waitGone(find.text('Retry'));
        },
        'single-retry': () {
          expect(attempts, 2);
          expect(requests, 1);
        },
      },
      teardown: {
        'close': () async {
          if (!release.isCompleted) release.complete();
          client.close(force: true);
          await server?.close(force: true);
        },
      },
    );
  });
}
