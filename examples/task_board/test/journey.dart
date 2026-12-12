import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:task_backend/tasks.dart';
import 'package:task_board/main.dart';

void registerJourney() {
  testWidgets('guest creates and completes a task, then clears both tables', (
    tester,
  ) async {
    final db = TaskBackend();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [backendProvider.overrideWithValue(db)],
        child: const TaskBoard(),
      ),
    );
    Future<void> tap(String key) async {
      final button = find.byKey(Key(key));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle(
        const Duration(milliseconds: 50),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );
    }

    await tap('start');
    await tap('add');
    expect(find.text('Enter a task of 1 to 80 characters.'), findsOneWidget);
    expect(db.storedTasks, isEmpty);
    expect(db.receiptCount, 0);
    await tester.enterText(find.byKey(const Key('title')), 'Check attendance');
    await tap('add');
    expect(find.text('Check attendance'), findsOneWidget);
    final task = db.storedTasks.single;
    expect(task.title, 'Check attendance');
    expect(task.done, isFalse);
    expect(db.receiptCount, 0);
    await tap('complete-${task.id}');
    expect(find.textContaining('1 of 1 complete'), findsOneWidget);
    expect(db.storedTasks.single.done, isTrue);
    final result = db.inspect(task.owner);
    await tap('reset');
    expect(db.storedTasks, isEmpty);
    expect(db.receiptCount, 0);
    expect(find.byKey(const Key('start')), findsOneWidget);
    // A negative control can deliberately fail after cleanup without editing code.
    const expected = int.fromEnvironment('EXPECTED_RECEIPTS', defaultValue: 1);
    expect(result.receipts, expected, reason: 'worker receipt count');
  });
}
