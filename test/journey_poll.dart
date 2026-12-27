import 'dart:async';
import '../templates/flutter/journey_poll.dart';

Future<void> checkJourneyPoll() async {
  const tick = Duration(milliseconds: 2);
  JobRead row(
    JobState state, {
    String job = 'owned',
    String generation = 'new',
  }) => (job: job, generation: generation, state: state);
  Future<({int reads, int retries})> poll(
    Future<JobRead> Function() read, {
    Future<void>? cancel,
    Duration timeout = const Duration(seconds: 2),
  }) => pollJob(
    job: 'owned',
    generation: 'new',
    read: read,
    interval: tick,
    maxReads: 3,
    timeout: timeout,
    cancel: cancel,
  );
  Future<void> rejects(
    Future<Object> result,
    String reason,
    int reads, {
    int retries = 0,
  }) async {
    try {
      await result;
    } on JobPollError catch (error) {
      if (error.reason == reason &&
          error.reads == reads &&
          error.retries == retries &&
          !error.toString().contains('private'))
        return;
    }
    throw StateError('Expected job $reason');
  }

  final states = [JobState.pending, JobState.retryable, JobState.completed];
  final result = await poll(() async => row(states.removeAt(0)));
  if (result != (reads: 3, retries: 1))
    throw StateError('Incorrect poll counts');
  await rejects(poll(() async => row(JobState.failed)), 'failed', 1);
  await rejects(
    poll(() async => row(JobState.completed, job: 'other')),
    'stale',
    1,
  );
  await rejects(
    poll(() async => row(JobState.completed, generation: 'old')),
    'stale',
    1,
  );
  await rejects(poll(() async => row(JobState.pending)), 'exhausted', 3);
  await rejects(
    poll(() async => row(JobState.retryable)),
    'exhausted',
    3,
    retries: 3,
  );
  await rejects(poll(() async => throw StateError('private')), 'read-error', 1);
  await rejects(
    poll(
      () => Completer<JobRead>().future,
      timeout: const Duration(milliseconds: 100),
    ),
    'timeout',
    1,
  );
  await rejects(
    poll(() async => row(JobState.completed), cancel: Future.value()),
    'cancelled',
    0,
  );

  // Cancel the observer with a read still in flight. Neither that job nor a
  // different queued job may be drained. A late reply cannot restart polling.
  final stop = Completer<void>();
  final started = Completer<void>();
  final jobs = {'owned': Completer<JobRead>(), 'other': Completer<JobRead>()};
  var calls = 0;
  final observed = poll(() {
    calls++;
    started.complete();
    return jobs['owned']!.future;
  }, cancel: stop.future);
  await started.future;
  stop.complete();
  await rejects(observed, 'cancelled', 1);
  if (jobs.values.any((j) => j.isCompleted))
    throw StateError('Unexpected job completion');
  jobs['owned']!.complete(row(JobState.pending));
  await Future<void>.delayed(tick * 5);
  if (calls != 1 || jobs['other']!.isCompleted)
    throw StateError('Unexpected read after cancellation');
}
