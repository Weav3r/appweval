import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:appweval/src/runner.dart';
import 'package:appweval/src/synthetic_capture.dart';

void checkSyntheticCapture() {
  const prefix = 'APPWEVAL_PIXELS_V1:';
  final pixels = base64Encode([17, 34, 51, 255, 0, 0, 0, 0]);
  final first = 'badge:2:2:0:$pixels';
  final second = 'badge:2:2:1:$pixels';
  String row(String payload, [int id = 1]) =>
      jsonEncode({'type': 'print', 'testID': id, 'message': '$prefix$payload'});
  const finish =
      '{"type":"testDone","testID":1,"hidden":false,"result":"success"}';
  const done = '{"type":"done","success":true}';
  final capture = SyntheticCapture('badge');
  final events = Events(journey: true, capture: capture)
    ..line(row(first))
    ..line(row(second))
    ..line(finish)
    ..line(done);
  final report = events.result(0);
  if (report['outcome'] != 'passed' ||
      jsonEncode(report).contains(pixels) ||
      events.result(0, stopped: 'timeout')['reason'] != 'timeout') {
    throw StateError('Incorrect screenshot outcome or raw output');
  }
  final png = capture.png();
  final bytes = ByteData.sublistView(png);
  final length = bytes.getUint32(33);
  if (bytes.getUint32(16) != 2 ||
      bytes.getUint32(20) != 2 ||
      png.length != length + 57 ||
      zlib.decode(png.sublist(41, 41 + length)).join(',') !=
          '0,17,34,51,255,255,255,0,17,34,51,255,255,255') {
    throw StateError('Unexpected synthetic PNG');
  }
  for (final rows in <List<String>>[
    [],
    [row(first)],
    [row(second), row(first)],
    [row(first), row(second, 2)],
    [row(first), row(second), row(first)],
    [row(first), finish, row(second)],
    [row('other:2:2:0:$pixels'), row(second)],
    [row('badge:641:1:0:$pixels')],
    [row('badge:2:481:0:$pixels')],
    [row('badge:1:1:0:$pixels')],
    [row('badge:1:1:0:not-valid!')],
    [row('badge:1:1:0:/wAAAA==')],
    [row(first), row(second), '${finish.replaceFirst('false', 'true')}'],
  ]) {
    final rejected = SyntheticCapture('badge');
    final bad = Events(journey: true, capture: rejected);
    for (final line in [...rows, finish, done]) {
      bad.line(line);
    }
    if (bad.result(0)['outcome'] != 'error' || rejected.complete) {
      throw StateError('Accepted incomplete or malformed capture');
    }
  }
  final disabled = Events(journey: true)
    ..line(row(first))
    ..line(row(second))
    ..line(finish)
    ..line(done);
  if (jsonEncode(disabled.result(0)) != jsonEncode(report))
    throw StateError('Unexpected image output');
  final failed = Events(journey: true, capture: SyntheticCapture('badge'))
    ..line(row(first))
    ..line(row(second))
    ..line(finish.replaceFirst('success', 'error'))
    ..line(done);
  if (failed.result(1)['outcome'] != 'failed' || failed.capture!.complete)
    throw StateError('Failed capture masked test failure');
}
