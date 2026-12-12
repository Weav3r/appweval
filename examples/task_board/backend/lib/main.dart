import 'tasks.dart';

// Synthetic function smoke check. Each invocation owns a fresh, empty board.
// No actor, project, database or endpoint can be supplied in the request.
Future<dynamic> main(dynamic context) async {
  final dynamic request = context.req;
  if (request.path == '/health') return context.res.text('ok');
  if (request.method != 'POST' || request.path != '/check') {
    return context.res.json({'error': 'Expected POST /check'}, 404);
  }
  final Object? body = request.bodyJson;
  if (body is! Map || body.length != 1 || body['title'] is! String) {
    return context.res.json({'error': 'Expected only a task title'}, 400);
  }
  final db = TaskBackend();
  final guest = await db.signIn();
  final int receipts;
  try {
    final task = guest.create(body['title'] as String);
    await guest.complete(task.id);
    receipts = db.inspect(guest.actor).receipts;
  } on FormatException {
    return context.res.json({'error': 'Invalid task title'}, 400);
  } finally {
    guest.close();
  }
  final clean = db.storedTasks.isEmpty && db.receiptCount == 0;
  return context.res.json({
    'synthetic': true,
    'receipts': receipts,
    'clean': clean,
  }, clean && receipts == 1 ? 200 : 500);
}
