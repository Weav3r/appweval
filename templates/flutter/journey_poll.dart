import 'dart:async';

// The reader owns tenant, attempt and content checks. Never submit or replay
// a mutation here. Only pending and explicitly retryable reads are repeated.
enum JobState { pending, retryable, failed, completed }

class JobPollError implements Exception {
  final String reason;
  final int reads, retries;
  const JobPollError(this.reason, this.reads, this.retries);
  @override
  String toString() => 'Job $reason (reads: $reads, retries: $retries)';
}

typedef JobRead = ({String job, String generation, JobState state});

Future<({int reads, int retries})> pollJob({
  required String job,
  required String generation,
  required Future<JobRead> Function() read,
  Duration timeout = const Duration(seconds: 30),
  Duration interval = const Duration(milliseconds: 250),
  int maxReads = 60,
  Future<void>? cancel,
}) async {
  if (job.isEmpty ||
      generation.isEmpty ||
      timeout <= Duration.zero ||
      interval <= Duration.zero ||
      maxReads < 1 ||
      maxReads > 1000) {
    throw ArgumentError('Invalid job poll bounds or identity');
  }
  var reads = 0, retries = 0;
  final done = Completer<({int reads, int retries})>();
  final elapsed = Stopwatch()..start();
  Timer? next;
  void fail(String reason) {
    if (!done.isCompleted) {
      done.completeError(JobPollError(reason, reads, retries));
    }
  }

  final deadline = Timer(timeout, () => fail('timeout'));
  cancel?.then(
    (_) => fail('cancelled'),
    onError: (Object _) => fail('cancelled'),
  );
  Future<void> sample() async {
    if (done.isCompleted) return;
    if (elapsed.elapsed >= timeout) return fail('timeout');
    reads++;
    try {
      final value = await read();
      if (done.isCompleted) return;
      if (elapsed.elapsed >= timeout) return fail('timeout');
      if (value.job != job || value.generation != generation)
        return fail('stale');
      switch (value.state) {
        case JobState.failed:
          return fail('failed');
        case JobState.completed:
          return done.complete((reads: reads, retries: retries));
        case JobState.retryable:
          retries++;
        case JobState.pending:
          break;
      }
      if (reads >= maxReads) return fail('exhausted');
      next = Timer(interval, sample);
    } catch (_) {
      fail('read-error');
    }
  }

  next = Timer(Duration.zero, sample);
  try {
    return await done.future;
  } finally {
    next?.cancel();
    deadline.cancel();
  }
}
