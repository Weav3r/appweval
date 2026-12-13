import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:task_backend/guest_board.dart';
import 'package:task_board/main.dart';

class RecordingBoard extends GuestBoard {
  RecordingBoard({required super.runId, super.onActor, super.onAllocation});
  GuestSession? current;
  @override
  Future<GuestSession> signIn() async => current = await super.signIn();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('real guest UI persists, reloads, completes and retires tasks', (
    tester,
  ) async {
    if (!const bool.fromEnvironment('TODO_RECEIPT_CHECK')) {
      throw StateError('Active worker requires supervised receipt cleanup');
    }
    const run = String.fromEnvironment('TODO_RUN');
    const directory = String.fromEnvironment('TODO_JOURNAL');
    if (!RegExp(r'^fx-[0-9a-f]{32}$').hasMatch(run) || directory.isEmpty) {
      throw StateError('Explicit operator run and private journal required');
    }
    final dir = Directory(directory);
    if (dir.resolveSymbolicLinksSync() != directory ||
        dir.statSync().mode & 63 != 0) {
      throw StateError('Private journal required');
    }
    final journal = File('$directory/actors.json');
    journal.createSync(exclusive: true);
    final actors = <String>[];
    final allocations = <String, String>{};
    void save() {
      final staging = File('$directory/actors.tmp');
      staging.writeAsStringSync(
        jsonEncode({'run': run, 'actors': actors, 'tasks': allocations}),
        flush: true,
      );
      staging.renameSync(journal.path);
    }

    final board = RecordingBoard(
      runId: run,
      onActor: (actor) {
        actors.add(actor);
        save();
      },
      onAllocation: (actor, id) {
        allocations[id] = actor;
        save();
      },
    );
    Future<void> tap(String key) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      // Async HTTP work can remain pending after animations settle.
      for (var i = 0; i < 300; i++) {
        final found = find.byKey(Key(key));
        if (found.evaluate().isEmpty) break;
        final button = tester.widget(found);
        final busy = button is ButtonStyleButton && button.onPressed == null;
        if (!busy) break;
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    final witness = await board.signIn();
    for (var cycle = 0; cycle < 2; cycle++) {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [backendProvider.overrideWithValue(board)],
          child: const TaskBoard(live: true),
        ),
      );
      await tap('start');
      expect(find.byKey(const Key('title')), findsOneWidget);
      await tap('add');
      expect(find.text('Enter a task of 1 to 80 characters.'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('title')),
        'Live Flutter task $cycle',
      );
      await tap('add');
      expect(find.text('Live Flutter task $cycle'), findsOneWidget);
      final id = allocations.keys.last;
      final guest = board.current!;
      await guest.refresh();
      expect(guest.list().single.id, id);
      expect(guest.list().single.done, isFalse);
      await tap('complete-$id');
      for (
        var i = 0;
        i < 300 && find.textContaining('1 of 1 complete').evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('1 of 1 complete'), findsOneWidget);
      await Future.wait([guest.complete(id), guest.complete(id)]);
      await guest.refresh();
      expect(guest.list().single.done, isTrue);
      {
        File('$directory/ready-$cycle').createSync(exclusive: true);
        for (final expected in [true, false]) {
          final deadline = DateTime.now().add(
            Duration(seconds: expected ? 40 : 90),
          );
          while (await guest.hasReceipt(id) != expected) {
            if (DateTime.now().isAfter(deadline)) {
              fail('Timed out waiting for worker receipt or scoped retirement');
            }
            await tester.pump(const Duration(milliseconds: 700));
          }
          if (expected) {
            expect(witness.actor, isNot(guest.actor));
            final foreign = await witness.tables.listRows(
              databaseId: 'todo',
              tableId: 'completion_receipts',
              total: true,
            );
            expect(foreign.total, 0);
            expect(foreign.rows, isEmpty);
            expect(await guest.hasReceipt(id), isTrue);
            File('$directory/seen-$cycle').createSync(exclusive: true);
          }
        }
      }
      await tap('reset');
      expect(find.byKey(const Key('start')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
    await witness.close();
    expect(actors.toSet(), hasLength(3));
    expect(allocations, hasLength(2));
  });
}
