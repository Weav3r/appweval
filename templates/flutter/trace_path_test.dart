// Only for the paired offline harness. No dashboard URL, service credentials,
// arbitrary input or selectable route is available to the Flutter process.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'journey_actions.dart';
import 'journey_request.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('the requested work completes', (tester) async {
    if (!const bool.fromEnvironment('APPWEVAL_PAIRED') ||
        JourneyRequest.run.isEmpty)
      throw StateError('Paired harness required');
    final attempt = JourneyRequest();
    final ui = JourneyActions(tester, timeout: const Duration(seconds: 12));
    var label = 'Start';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, update) => TextButton(
                onPressed: label != 'Start'
                    ? null
                    : () async {
                        update(() => label = 'Pending');
                        final token = attempt.begin()!;
                        await File('/tmp/request').writeAsString(token);
                        final parts = (await File(
                          '/tmp/reply',
                        ).readAsString()).split(':');
                        if (parts.length != 4 ||
                            parts[2] != '202' ||
                            parts.first != token ||
                            int.parse(parts[1]) <= 0 ||
                            !{'completed', 'unconfirmed'}.contains(parts.last))
                          throw StateError('Invalid receipt');
                        attempt.finish(
                          echo: parts.first,
                          status: int.parse(parts[2]),
                        );
                        update(
                          () => label = parts.last == 'completed'
                              ? 'Ready'
                              : 'Unconfirmed',
                        );
                      },
                child: Text(label),
              ),
            ),
          ),
        ),
      ),
    );
    await ui.tap(find.text('Start'), onDispatch: attempt.bindTap);
    await ui.waitFor(find.text('Ready'));
  });
}
