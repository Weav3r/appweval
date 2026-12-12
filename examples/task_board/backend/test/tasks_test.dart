import 'package:task_backend/main.dart' as handler;
import 'package:task_backend/tasks.dart';
import 'package:test/test.dart';

void main() {
  test(
    'function checks one synthetic task and rejects actor overrides',
    () async {
      Future<dynamic> invoke(Map<String, String> body) => handler.main((
        req: (method: 'POST', path: '/check', bodyJson: body),
        res: (json: (Map result, int status) => (status, result)),
      ));
      final (code, result) = await invoke({'title': 'Review'}) as (int, Map);
      expect(code, 200);
      expect(result, {'synthetic': true, 'receipts': 1, 'clean': true});
      expect((await invoke({'title': '  '})).$1, 400);
      expect((await invoke({'title': 'Review', 'actor': 'other'})).$1, 400);
    },
  );
  test('invalid submissions never create tasks', () async {
    final db = TaskBackend();
    final guest = await db.signIn();
    for (final title in ['  ', 'x' * 81]) {
      expect(() => guest.create(title), throwsFormatException);
    }
    expect(guest.list(), isEmpty);
    expect(guest.create('  Write notes  ').title, 'Write notes');
  });

  test('guests cannot see, finish or delete each other’s tasks', () async {
    final db = TaskBackend();
    final alice = await db.signIn();
    final bob = await db.signIn();
    final task = alice.create('Private');
    expect(bob.list(), isEmpty);
    await expectLater(bob.complete(task.id), throwsStateError);
    expect(alice.list().single.done, isFalse);
    bob.create('Other');
    bob.close();
    bob.close();
    expect(() => bob.create('Expired'), throwsStateError);
    expect(db.inspect(bob.actor), (tasks: 0, receipts: 0));
    expect(db.inspect(alice.actor), (tasks: 1, receipts: 0));
  });

  test('duplicate completion events create one receipt', () async {
    final db = TaskBackend();
    final guest = await db.signIn();
    final task = guest.create('Submit');
    await Future.wait([guest.complete(task.id), guest.complete(task.id)]);
    expect(guest.list().single.done, isTrue);
    expect(db.inspect(guest.actor), (tasks: 1, receipts: 1));
  });

  test('late event cannot resurrect data after cleanup', () async {
    final db = TaskBackend();
    final guest = await db.signIn();
    final pending = guest.complete(guest.create('Submit').id);
    guest.close();
    await pending;
    expect(db.inspect(guest.actor), (tasks: 0, receipts: 0));
  });
}
