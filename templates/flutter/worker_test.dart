// Synthetic queue in the disposable Linux sandbox. No dashboard, Appwrite
// project or external worker. Adapt the receipt checks to a reviewed backend.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'function_test.dart' show functionScreen;
import 'journey_actions.dart';
import 'journey_function.dart';
import 'journey_poll.dart';
import 'journey_readback.dart';
import 'journey_request.dart';

const _dir = '/tmp/home/worker-example';
Future<void> _write(String name, Map<String, Object> data) async {
  final file = await File('$_dir/$name.tmp').create(exclusive: true);
  await file.writeAsString(jsonEncode(data), flush: true);
  await file.rename('$_dir/$name');
}

Future<Map> _read(String name) async =>
    jsonDecode(await File('$_dir/$name').readAsString()) as Map;

// A distinct isolate consumes only the queued record, not the UI's state.
Future<void> _consume() async {
  final job = await _read('queue');
  final supported = job['version'] == 1;
  if (supported) {
    await _write('output', {
      'job': job['job'],
      'request': job['request'],
      'ready': true,
    });
  }
  await _write('worker', {
    'request': job['request'],
    'job': job['job'],
    'result': supported ? 'completed' : 'unsupported-version',
  });
}

Future<JourneyReply> _handle(Object? input, String? request) async {
  if (input is! Map || input['action'] != 'check')
    return (status: 400, body: null);
  final id = DateTime.now().microsecondsSinceEpoch;
  final job = 'job-$id';
  final generation = request ?? 'offline';
  await _write('queue', {
    'request': generation,
    'execution': id,
    'job': job,
    'version': 1,
  });
  // A receipt is terminal even if the worker rejected the job. Preserve the
  // rejection for the independent reader and trace below.
  final work = Isolate.run(_consume);
  final receipt = pollJob(
    job: job,
    generation: generation,
    interval: const Duration(milliseconds: 25),
    timeout: const Duration(seconds: 3),
    read: () async {
      final ready = await File('$_dir/worker').exists();
      final row = await _read(ready ? 'worker' : 'queue');
      return (
        job: row['job'] as String,
        generation: row['request'] as String,
        state: !ready
            ? JobState.pending
            : switch (row['result']) {
                'completed' => JobState.completed,
                _ => JobState.failed,
              },
      );
    },
  );
  var ok = true;
  try {
    await Future.wait<void>([
      work,
      receipt.then<void>((_) {}),
    ], eagerError: true);
  } on JobPollError catch (error) {
    if (error.reason != 'failed') rethrow;
    ok = false;
  }
  final status = ok ? 200 : 503;
  await _write('execution', {'id': id, 'status': status});
  return (status: status, body: {'ready': ok, 'execution': id});
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('a queued request produces a receipt and a visible result', (
    tester,
  ) async {
    final directory = Directory(_dir);
    if (Platform.environment['HOME'] != '/tmp/home' || directory.existsSync())
      throw StateError('Expected fresh storage');
    await directory.create();
    final endpoint = await JourneyFunction.startWithRequest(_handle);
    try {
      final ui = JourneyActions(tester, timeout: const Duration(seconds: 5));
      final attempt = JourneyRequest();
      JourneyReply? response;
      await tester.pumpWidget(
        functionScreen((input) async {
          final result = await endpoint.invoke(input, trace: attempt);
          response = result;
          return result;
        }),
      );
      await ui.tap(find.text('Check'), onDispatch: attempt.bindTap);
      await ui.waitUntil(() => response != null);
      // Check durable output, including the rejection path, before the UI
      // assertion. Never derive the worker result from the HTTP status.
      await expectReadback('worker');
      final execution = await _read('execution');
      final queue = await _read('queue');
      final worker = await _read('worker');
      attempt.join(
        executionId: (response!.body as Map)['execution'],
        execution: (
          id: execution['id'] as int,
          status: execution['status'] as int,
        ),
        enqueue: (
          request: queue['request'] as String,
          execution: queue['execution'] as int,
          job: queue['job'] as String,
        ),
        worker: (
          request: worker['request'] as String,
          job: worker['job'] as String,
          outcome: switch (worker['result']) {
            'completed' => WorkerOutcome.completed,
            'unsupported-version' => WorkerOutcome.unsupportedVersion,
            _ => throw StateError('Unknown worker outcome'),
          },
        ),
      );
      await ui.waitFor(find.text('Ready'));
    } finally {
      await endpoint.close();
    }
  });
}
