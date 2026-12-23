import 'dart:async';
import 'dart:convert';
import 'package:appweval/src/config.dart';
import 'package:appweval/src/journey_evidence.dart';
import 'package:appweval/src/runner.dart';
import '../templates/flutter/journey_stages.dart';

Future<void> checkJourneyStages() async {
  const input = {
    'test': 'integration_test/smoke_test.dart',
    'prerequisites': ['actor', 'ready'],
    'teardown': ['release', 'empty'],
    'timeoutSeconds': 75,
  };
  for (final bad in [
    {'timeoutSeconds': 901},
    {'timeoutSeconds': '3'},
    {'command': 'anything'},
    {
      'prerequisites': ['same', 'same'],
    },
    {
      'teardown': ['private data'],
    },
    {'test': 'test/widget_test.dart'},
  ]) {
    try {
      JourneySpec.parse({...input, ...bad});
      throw StateError('Accepted unsafe stage configuration');
    } on FormatException {
      /* Expected. */
    }
  }
  final spec = JourneySpec.parse(input);
  if (spec.signature != 'actor,ready:release,empty')
    throw StateError('Wrong signature');
  for (final fail in ['', 'actor', 'ready', 'body', 'release', 'empty']) {
    final calls = <String>[];
    final events = Events(journey: true, stages: JourneyEvidence(spec));
    void step(String name) {
      calls.add(name);
      if (name == fail || fail == 'body' && name == 'release')
        throw StateError('private-$name');
    }

    Object? caught;
    try {
      await runZoned(
        () => runJourney(
          prerequisites: {
            'actor': () => step('actor'),
            'ready': () async => step('ready'),
          },
          body: () async => step('body'),
          teardown: {
            'release': () async => step('release'),
            'empty': () => step('empty'),
          },
        ),
        zoneSpecification: ZoneSpecification(
          print: (_, _, _, line) {
            events.line(
              jsonEncode({'type': 'print', 'testID': 3, 'message': line}),
            );
          },
        ),
      );
    } catch (error) {
      caught = error;
    }
    final ok = fail.isEmpty;
    if ((ok && caught != null) ||
        (!ok && (caught as StateError).message != 'private-$fail')) {
      throw StateError('Original failure lost');
    }
    if (calls.join(',') !=
        [
          'actor',
          if (fail != 'actor') 'ready',
          if (!['actor', 'ready'].contains(fail)) 'body',
          'release',
          'empty',
        ].join(',')) {
      throw StateError('Incorrect stage order');
    }
    events.line(
      jsonEncode({
        'type': 'testDone',
        'testID': 3,
        'result': ok ? 'success' : 'error',
        'hidden': false,
      }),
    );
    events.line(jsonEncode({'type': 'done', 'success': ok}));
    final result = events.result(ok ? 0 : 1);
    final stages = result['stages'] as Map;
    if (result['outcome'] != (ok ? 'passed' : 'failed') ||
        jsonEncode(result).contains('private') ||
        stages['teardown']['empty'] !=
            (fail == 'empty' ? 'failed' : 'passed') ||
        stages['body'] !=
            (!calls.contains('body')
                ? 'not-reported'
                : fail == 'body'
                ? 'failed'
                : 'passed')) {
      throw StateError('Incorrect stage evidence');
    }
  }
  const valid = [
    'prerequisite:actor:passed',
    'prerequisite:ready:passed',
    'body:run:passed',
    'teardown:release:passed',
    'teardown:empty:passed',
  ];
  for (final markers in [
    <String>[],
    valid.take(4),
    valid.reversed,
    [...valid, valid.last],
    [...valid.take(4), 'teardown:empty:failed'],
    [...valid, 'private-value'],
    valid,
  ]) {
    final events = Events(journey: true, stages: JourneyEvidence(spec));
    for (final marker in markers) {
      events.line(
        jsonEncode({
          'type': 'print',
          'testID': identical(markers, valid) && marker == valid.last ? 4 : 3,
          'message': 'APPWEVAL_STAGE_V1:$marker',
        }),
      );
    }
    events.line(
      '{"type":"testDone","testID":3,"hidden":false,"result":"success"}',
    );
    events.line('{"type":"done","success":true}');
    if (events.result(0)['outcome'] != 'error' ||
        jsonEncode(events.result(0)).contains('private')) {
      throw StateError('Invalid or incomplete stage evidence passed');
    }
  }
}
