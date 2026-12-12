import 'package:dart_appwrite/dart_appwrite.dart';
import 'package:task_backend/tables_board.dart';
import 'package:task_backend/testing/fake_tables.dart';
import 'package:test/test.dart';

void main() {
  test(
    'SDK scopes tasks and receipts by guest and run, including duplicate completions',
    () async {
      final transport = FakeTables();
      final board = TablesBoard(transport);
      final other = TablesBoard(transport);
      final a = await board.signIn();
      final b = await board.signIn();
      final c = await other.signIn();
      expect(a.actor, isNot(b.actor));
      expect(board.runId, isNot(other.runId));
      await expectLater(a.create('  '), throwsFormatException);
      await expectLater(a.create('x' * 81), throwsFormatException);
      expect(transport.rows, isEmpty);
      final task = await a.create('  Example  ');
      final second = await b.create('Other guest');
      final third = await c.create('Other run');
      expect(task.title, 'Example');
      expect(b.list(), [second]);
      await expectLater(b.complete(task.id), throwsStateError);
      await expectLater(c.complete(task.id), throwsStateError);
      expect(transport.rows['tasks/${task.id}']!['done'], isFalse);
      await Future.wait([a.complete(task.id), a.complete(task.id)]);
      expect(transport.rows, hasLength(4));
      final receipt = transport.rows['completion_receipts/${task.id}']!;
      expect(receipt['taskId'], task.id);
      for (final row in [receipt, transport.rows['tasks/${task.id}']!]) {
        expect(row['ownerId'], a.actor);
        expect(row['runId'], board.runId);
        expect(row[r'$permissions'], ['read("user:${a.actor}")']);
      }
      expect(a.list().single.done, isTrue);
      await a.close();
      await a.close();
      expect(
        transport.rows.keys,
        unorderedEquals(['tasks/${second.id}', 'tasks/${third.id}']),
      );
      await b.close();
      await c.close();
      expect(transport.rows, isEmpty);
    },
  );

  test(
    'cleanup waits for in-flight completion and refuses late jobs',
    () async {
      final transport = FakeTables();
      final guest = await TablesBoard(transport).signIn();
      final task = await guest.create('Test');
      final pending = guest.complete(task.id);
      final retired = guest.close();
      await pending;
      await retired;
      await expectLater(guest.complete(task.id), throwsStateError);
      await expectLater(guest.create('Late'), throwsStateError);
      expect(transport.rows, isEmpty);
    },
  );

  test('foreign receipt conflict cannot be adopted or deleted', () async {
    final transport = FakeTables();
    final guest = await TablesBoard(transport).signIn();
    final task = await guest.create('Test');
    final key = 'completion_receipts/${task.id}';
    transport.rows[key] = {'taskId': task.id, 'ownerId': 'foreign'};
    await expectLater(
      guest.complete(task.id),
      throwsA(isA<AppwriteException>()),
    );
    expect(guest.list().single.done, isFalse);
    await expectLater(guest.close(), throwsStateError);
    expect(transport.rows.keys, unorderedEquals([key, 'tasks/${task.id}']));
  });

  test(
    'changed scope or permission blocks cleanup before any deletion',
    () async {
      final transport = FakeTables();
      final guest = await TablesBoard(transport).signIn();
      final task = await guest.create('Test');
      await guest.complete(task.id);
      final row = transport.rows['tasks/${task.id}']!;
      for (final e in <String, Object>{
        'runId': 'other',
        'ownerId': 'foreign',
        r'$permissions': ['read("any")'],
      }.entries) {
        final saved = row[e.key];
        row[e.key] = e.value;
        await expectLater(guest.close(), throwsStateError);
        expect(transport.rows, hasLength(2));
        row[e.key] = saved;
      }
      await guest.close();
      expect(transport.rows, isEmpty);
    },
  );
}
