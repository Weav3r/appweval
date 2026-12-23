import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'journey_readback.dart';
import 'journey_stages.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('selection survives a fresh reader', (tester) async {
    if (Platform.environment['APPWEVAL_DART'] == null ||
        Platform.environment['HOME'] != '/tmp/home') {
      throw StateError('Run this example in an appweval journey');
    }
    final file = File('/tmp/home/selection.json');
    var owned = false;
    var selected = false;
    late Future<void> pending;
    Future<void> save() async {
      await file.create(exclusive: true);
      owned = true;
      await file.writeAsString(
        jsonEncode({'selected': selected, 'writer': pid}),
        flush: true,
      );
    }

    await runJourney(
      prerequisites: {
        'fresh': () async {
          expect(await file.exists(), isFalse);
          // A reader that always confirms must fail this control.
          await expectLater(
            expectReadback('selection'),
            throwsA(
              isA<StateError>().having(
                (error) => error.message,
                'reason',
                'Readback not confirmed',
              ),
            ),
          );
        },
      },
      body: () async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, update) => TextButton(
                  onPressed: () {
                    update(() => selected = true);
                    pending = save();
                  },
                  child: Text(selected ? 'Selected' : 'Select'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byType(TextButton));
        await pending;
        await tester.pump();
      },
      assertions: {
        'visible': () => expect(find.text('Selected'), findsOneWidget),
        'persisted': () => expectReadback('selection'),
      },
      teardown: {
        'release': () async {
          if (owned) await file.delete();
        },
        'empty': () async => expect(await file.exists(), isFalse),
      },
    );
  });
}
