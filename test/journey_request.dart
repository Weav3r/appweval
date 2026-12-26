import 'dart:async';
import '../templates/flutter/journey_request.dart';

void main() {
  final lines = <String>[];
  runZoned(
    () {
      for (final fault in [
        'none',
        'echo',
        'execution',
        'status',
        'parent',
        'enqueue',
        'worker',
        'job',
        'blank',
        'reuse',
      ]) {
        final attempt = JourneyRequest()..bindTap(1);
        final token = attempt.begin()!;
        attempt.finish(echo: fault == 'echo' ? 'private' : token, status: 200);
        final job = fault == 'blank' ? '' : 'private-job';
        void join() => attempt.join(
          executionId: 7,
          execution: (
            id: fault == 'execution' ? 8 : 7,
            status: fault == 'status' ? 500 : 200,
          ),
          enqueue: (
            request: fault == 'enqueue' ? 'private' : token,
            execution: fault == 'parent' ? 8 : 7,
            job: job,
          ),
          worker: (
            request: fault == 'worker' ? 'private' : token,
            job: fault == 'job' ? 'private' : job,
            outcome: WorkerOutcome.completed,
          ),
        );
        if (fault == 'reuse') join();
        var refused = false;
        try {
          join();
        } on StateError {
          refused = true;
        }
        if (refused != (fault != 'none'))
          throw StateError('Incorrect receipt validation');
      }
    },
    zoneSpecification: ZoneSpecification(
      print: (_, _, _, line) => lines.add(line),
    ),
  );
  if (lines.where((s) => s.endsWith(':worker:completed')).length != 2 ||
      lines.any((s) => s.contains('private')))
    throw StateError('Unsafe receipt marker');
}
