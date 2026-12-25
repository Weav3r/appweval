import 'dart:convert';
import 'package:appweval/src/runner.dart';

void checkJourneyDiagnostics() {
  const marker = 'APPWEVAL_UI_V1:2:input:not-accepted';
  String message(int id, String text) =>
      jsonEncode({'type': 'print', 'testID': id, 'message': text});
  String finish(int id, String result) => jsonEncode({
    'type': 'testDone',
    'testID': id,
    'result': result,
    'hidden': false,
  });
  final events = Events(journey: true)
    ..line(message(1, 'APPWEVAL_UI_V1:1:tap:ambiguous'))
    ..line(message(2, 'private-label\n$marker\nprivate-value'))
    ..line(finish(1, 'success'))
    ..line(finish(2, 'error'));
  final result = events.result(1);
  if (result['reason'] != 'UI step 2 (input): not-accepted' ||
      result['outcome'] != 'failed' ||
      jsonEncode(result).contains('private') ||
      events.result(1, stopped: 'timeout')['reason'] != 'timeout') {
    throw StateError('Incorrect or unsafe journey diagnostic');
  }
  final overflow = Events(journey: true)
    ..line(message(4, 'APPWEVAL_UI_V1:1:wait:layout-overflow'))
    ..line(finish(4, 'error'));
  if (overflow.result(1)['reason'] != 'UI step 1 (wait): layout-overflow') {
    throw StateError('Missing overflow diagnostic');
  }
  final mismatch = Events(journey: true)
    ..line(message(6, 'APPWEVAL_TARGET_V1:actor'))
    ..line(finish(6, 'success'))
    ..line(message(7, 'private\nAPPWEVAL_TARGET_V1:tenant\nprivate'))
    ..line(finish(7, 'error'));
  if (mismatch.result(1)['reason'] != 'Journey target check failed: tenant' ||
      jsonEncode(mismatch.result(1)).contains('private')) {
    throw StateError('Unsafe or misattributed target failure');
  }
  for (final invalid in [
    'APPWEVAL_TARGET_V1:actor:private',
    'APPWEVAL_TARGET_V1:private',
    'APPWEVAL_UI_V1:1:wait:layout-overflow:private',
    '$marker:secret',
    'APPWEVAL_UI_V1:1:secret:missing',
    'APPWEVAL_UI_V1:12345:wait:missing',
    'APPWEVAL_UI_V1:1:tap:secret',
  ]) {
    final other = Events(journey: true)
      ..line(message(1, marker))
      ..line(finish(1, 'success'))
      ..line(message(2, invalid))
      ..line(finish(2, 'failure'))
      ..line(message(3, marker))
      ..line(finish(3, 'error'));
    if (other.result(1)['reason'] != 'Test failed') {
      throw StateError('Unrelated or malformed marker attributed to failure');
    }
  }
  final success = Events(journey: true)
    ..line(message(1, marker))
    ..line(finish(1, 'success'))
    ..line('{"type":"done","success":true}');
  if (success.result(0)['outcome'] != 'passed' ||
      success.result(0).containsKey('reason')) {
    throw StateError('Diagnostic marker changed a test result');
  }
}
