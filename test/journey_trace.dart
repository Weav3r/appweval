import 'dart:convert';
import 'package:appweval/src/journey_trace.dart';
import 'package:appweval/src/runner.dart';

void checkJourneyTrace() {
  const run = '1000000000000000-123456789abc';
  String marker(int test, String data, [String token = run]) => jsonEncode({
    'type': 'print',
    'testID': test,
    'message': 'APPWEVAL_TRACE_V1:$token:$data',
  });
  String done(int id, String result) => jsonEncode({
    'type': 'testDone',
    'testID': id,
    'hidden': false,
    'result': result,
  });
  final events = Events(journey: true, trace: JourneyTrace(run))
    ..line(marker(8, 'ui:1:tap:started'))
    ..line(marker(8, 'request:1:invoke:started'))
    ..line(marker(8, 'request:1:invoke:http-503'))
    ..line(marker(8, 'ui:1:tap:passed'))
    ..line(marker(8, 'ui:2:wait:started'))
    ..line(marker(7, 'ui:1:input:started'))
    ..line(marker(7, 'ui:1:input:passed'))
    ..line(marker(8, 'ui:2:wait:failed'))
    ..line(done(8, 'error'))
    ..line(done(7, 'success'));
  final result = events.result(1);
  final timeline = result['timeline'] as Map;
  if (timeline['lastPassed'] != 4 ||
      timeline['firstFailed'] != 8 ||
      timeline['events'][2]['link'] != 'echoed-id' ||
      timeline.containsKey('invalidMarkers') ||
      result['outcome'] != 'failed')
    throw StateError('Interleaved trace attribution failed');
  final invalid = Events(journey: true, trace: JourneyTrace(run))
    ..line(marker(2, 'request:1:invoke:started'))
    ..line(marker(1, 'request:1:invoke:http-200'))
    ..line(marker(1, 'request:1:invoke:started'))
    ..line(marker(2, 'request:1:invoke:http-200', 'wrong-run'))
    ..line(marker(2, 'request:1:invoke:unconfirmed'))
    ..line(marker(2, 'ui:1:input:private'))
    ..line(marker(2, 'ui:1:input:started'))
    ..line(done(2, 'success'))
    ..line(marker(2, 'ui:1:input:passed'))
    ..line('{"type":"done","success":true}');
  final summary = invalid.result(0);
  final trace = summary['timeline'] as Map;
  if (trace['invalidMarkers'] != true ||
      trace['unfinished'] != 1 ||
      trace['events'].length != 4 ||
      trace['events'][1]['link'] != 'unverified' ||
      summary['outcome'] != 'passed' ||
      jsonEncode(summary).contains('private') ||
      invalid.result(0, stopped: 'timeout')['reason'] != 'timeout')
    throw StateError('Unsafe trace handling');
  final receipts = Events(journey: true, trace: JourneyTrace(run))
    ..line(marker(5, 'ui:2:tap:started'))
    ..line(marker(5, 'request:7:invoke:started'))
    ..line(marker(5, 'origin:7:tap:2'))
    ..line(marker(5, 'ui:2:tap:passed'))
    ..line(marker(5, 'request:7:invoke:http-503'))
    ..line(marker(5, 'receipt:7:worker:unsupported-version'))
    ..line(done(5, 'error'));
  final linked = receipts.result(1)['timeline'] as Map;
  final eventsWithOrigin = linked['events'] as List;
  if (linked.containsKey('invalidMarkers') ||
      eventsWithOrigin[3]['tapStep'] != 2 ||
      eventsWithOrigin[4]['link'] != 'consumer-matched-ids' ||
      eventsWithOrigin[4]['tapStep'] != 2 ||
      eventsWithOrigin[4]['number'] != 7 ||
      eventsWithOrigin[4]['status'] != 'unsupported-version') {
    throw StateError('Missing explicit receipt linkage');
  }
  final forged = Events(journey: true, trace: JourneyTrace(run))
    ..line(marker(1, 'ui:1:tap:started'))
    ..line(marker(2, 'request:3:invoke:started'))
    ..line(marker(2, 'origin:3:tap:1'))
    ..line(marker(2, 'receipt:3:worker:completed'))
    ..line(marker(2, 'request:3:invoke:unlinked'))
    ..line(marker(2, 'receipt:3:worker:completed'))
    ..line(marker(1, 'request:4:invoke:started'))
    ..line(marker(1, 'request:4:invoke:http-200'))
    ..line(marker(2, 'receipt:4:worker:completed'))
    ..line(marker(1, 'receipt:4:worker:private'))
    ..line(marker(1, 'receipt:4:worker:completed'))
    ..line(marker(1, 'receipt:4:worker:failed'));
  final rejected = forged.result(0)['timeline'] as Map;
  if (rejected['invalidMarkers'] != true ||
      (rejected['events'] as List).where((e) => e['kind'] == 'worker').length !=
          1 ||
      jsonEncode(rejected).contains(RegExp('private|tapStep'))) {
    throw StateError('Untrusted receipt attribution');
  }
  final bounded = Events(journey: true, trace: JourneyTrace(run));
  for (var i = 1; i <= 200; i++) {
    bounded.line(marker(i, 'ui:1:tap:started'));
  }
  final partial = bounded.result(1, stopped: 'cancelled')['timeline'] as Map;
  if (partial['truncated'] != true || partial['events'].length != 96)
    throw StateError('Unbounded trace');
  final off = Events(journey: true)..line(marker(1, 'ui:1:tap:started'));
  if (off.result(1).containsKey('timeline'))
    throw StateError('Implicit tracing');
}
