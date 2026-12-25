// Offline UI controls only. This loopback peer does not authenticate real users.
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'journey_actions.dart';
import 'journey_stages.dart';

// The peer, not the widget, chooses the session identity and write permission.
class _Peer {
  String actor = 'owner';
  bool canWrite = true;
  bool expireAfterRead = false;
  bool active = true;
  int reads = 0, attempts = 0, changes = 0;
  int? lastStatus;

  Future<void> respond(HttpRequest request) async {
    await request.drain<void>();
    final response = request.response;
    if (request.method == 'GET' && request.uri.path == '/identity') {
      reads++;
      if (active) {
        response.write(actor);
        // Deterministic expiry between successful preflight and submission.
        if (expireAfterRead) active = false;
      } else {
        response.statusCode = HttpStatus.unauthorized;
      }
    } else if (request.method == 'POST' && request.uri.path == '/change') {
      attempts++;
      if (!active) {
        response.statusCode = HttpStatus.unauthorized;
      } else if (!canWrite) {
        response.statusCode = HttpStatus.forbidden;
      } else {
        changes++;
        response.statusCode = HttpStatus.noContent;
      }
      lastStatus = response.statusCode;
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('session and permission failures do not change state', (
    tester,
  ) async {
    final ui = JourneyActions(tester);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..findProxy = (_) => 'DIRECT';
    HttpServer? server;
    late _Peer peer;
    Uri endpoint(String path) => Uri.http('127.0.0.1:${server!.port}', path);

    Future<String> submit() async {
      final read = await client.getUrl(endpoint('/identity'));
      final identity = await read.close();
      final current = await utf8.decoder.bind(identity).join();
      if (identity.statusCode != HttpStatus.ok) return 'Sign in again';
      if (current != 'owner') return 'Wrong account';
      final write = await client.postUrl(endpoint('/change'));
      final result = await write.close();
      await result.drain<void>();
      return switch (result.statusCode) {
        HttpStatus.unauthorized => 'Sign in again',
        HttpStatus.forbidden => 'Not allowed',
        HttpStatus.noContent => 'Saved',
        _ => 'Unexpected response',
      };
    }

    Future<void> exercise(_Peer session, String expected, int? status) async {
      peer = session;
      var label = 'Submit';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, update) => TextButton(
                  onPressed: label != 'Submit'
                      ? null
                      : () async {
                          update(() => label = 'Pending');
                          final result = await submit();
                          update(() => label = result);
                        },
                  child: Text(label),
                ),
              ),
            ),
          ),
        ),
      );
      await ui.tap(find.text('Submit'));
      await ui.waitFor(find.text(expected));
      expect(peer.reads, 1);
      expect(peer.attempts, status == null ? 0 : 1);
      expect(peer.lastStatus, status);
      expect(peer.changes, status == HttpStatus.noContent ? 1 : 0);
    }

    await runJourney(
      body: () async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server!.listen((request) => peer.respond(request));
      },
      assertions: {
        'expired': () => exercise(
          _Peer()..expireAfterRead = true,
          'Sign in again',
          HttpStatus.unauthorized,
        ),
        'wrong-actor': () =>
            exercise(_Peer()..actor = 'other', 'Wrong account', null),
        'denied': () => exercise(
          _Peer()..canWrite = false,
          'Not allowed',
          HttpStatus.forbidden,
        ),
        'allowed': () => exercise(_Peer(), 'Saved', HttpStatus.noContent),
      },
      teardown: {
        'close': () async {
          client.close(force: true);
          await server?.close(force: true);
        },
      },
    );
  });
}
