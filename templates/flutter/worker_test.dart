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
import 'journey_readback.dart';
import 'journey_request.dart';

const _dir = '/tmp/home/worker-example';
Future<void> _write(String name, Map<String, Object> data) async {
  final file = await File('$_dir/$name').create(exclusive: true);
  await file.writeAsString(jsonEncode(data), flush: true);
}

Future<Map> _read(String name) async =>
    jsonDecode(await File('$_dir/$name').readAsString()) as Map;

// A distinct isolate consumes only the queued record, not the UI's state.
Future<void> _consume() async {
  final job = await _read('queue');
  final supported = job['version'] == 1;
  if (supported) await _write('output', {'job': job['job'], 'ready': true});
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
  await _write('queue', {
    'request': request ?? 'offline',
    'execution': id,
    'job': 'job-$id',
    'version': 1,
  });
  await Isolate.run(_consume);
  final ok = (await _read('worker'))['result'] == 'completed';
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
