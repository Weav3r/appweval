part of 'tasks.dart';

// A separate event-loop turn simulates delayed and duplicate delivery. Re-read
// the row so an event arriving after cleanup cannot recreate a receipt.
Future<void> _recordCompletion(TaskBackend db, String taskId) =>
    Future<void>(() {
      final task = db._tasks[taskId];
      if (task != null && task.done) {
        db._receipts.putIfAbsent(taskId, () => task.owner);
      }
    });
