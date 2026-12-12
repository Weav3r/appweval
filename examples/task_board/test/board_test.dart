import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:task_backend/tables_board.dart';
import 'package:task_backend/testing/fake_tables.dart';
import 'package:task_board/main.dart';
import 'journey.dart';

void main() {
  registerJourney();
  testWidgets('board awaits SDK persistence, completion and retirement', (
    tester,
  ) async {
    final transport = FakeTables();
    final board = TablesBoard(transport);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [backendProvider.overrideWithValue(board)],
        child: const TaskBoard(),
      ),
    );
    Future<void> tap(String name) async {
      await tester.tap(find.byKey(Key(name)));
      await tester.pumpAndSettle();
    }

    await tap('start');
    await tester.enterText(find.byKey(const Key('title')), 'Test SDK');
    await tap('add');
    final task = transport.rows.values.single;
    expect(task['title'], 'Test SDK');
    final id = task[r'$id'];
    await tap('complete-$id');
    expect(find.textContaining('1 of 1 complete'), findsOneWidget);
    expect(transport.rows['tasks/$id']!['done'], true);
    expect(transport.rows['completion_receipts/$id']!['taskId'], id);
    await tap('reset');
    expect(transport.rows, isEmpty);
    expect(find.byKey(const Key('start')), findsOneWidget);
  });
}
