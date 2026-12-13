import '../lib/main.dart' show receiptFor;

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void main() {
  const id = '0123456789abcdef0123456789abcdef';
  const owner = 'guest-1';
  const run = 'fx-0123456789abcdef0123456789abcdef';
  final task = <String, dynamic>{
    r'$id': id,
    r'$databaseId': 'todo',
    r'$tableId': 'tasks',
    r'$sequence': '7',
    'ownerId': owner,
    'runId': run,
    'done': true,
    r'$permissions': [
      'read("user:$owner")',
      'update("user:$owner")',
      'delete("user:$owner")',
    ],
  };
  final event = <String, dynamic>{
    r'$id': id,
    r'$sequence': '7',
    'ownerId': owner,
    'runId': run,
    'done': true,
  };

  final receipt = receiptFor(task, event, owner);
  check(
    receipt != null &&
        receipt['taskId'] == id &&
        receipt['ownerId'] == owner &&
        receipt['runId'] == run,
    'valid completion should produce its receipt',
  );
  check(receiptFor(task, event, 'spoofed-user') == null,
      'spoofed actor accepted');
  check(receiptFor(task, event, null) == null, 'missing actor accepted');

  final wrongAcl = Map<String, dynamic>.of(task)
    ..[r'$permissions'] = [
      'read("users")',
      'update("user:$owner")',
      'delete("user:$owner")'
    ];
  check(receiptFor(wrongAcl, event, owner) == null, 'wrong ACL accepted');

  final staleEvent = Map<String, dynamic>.of(event)..[r'$sequence'] = '6';
  check(receiptFor(task, staleEvent, owner) == null, 'stale event accepted');

  final falseCompletion = Map<String, dynamic>.of(event)..['done'] = false;
  check(receiptFor(task, falseCompletion, owner) == null,
      'false completion accepted');

  print('receipt contract checks passed');
}
