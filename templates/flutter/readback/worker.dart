import 'dart:convert';
import 'dart:io';
import '../journey_readback.dart';

Future<void> main() => reportReadback(() async {
  const dir = '/tmp/home/worker-example';
  Future<Map> read(String name) async =>
      jsonDecode(await File('$dir/$name').readAsString()) as Map;
  final queue = await read('queue');
  final execution = await read('execution');
  final worker = await read('worker');
  if (queue['execution'] is! int ||
      queue['execution'] != execution['id'] ||
      queue['request'] is! String ||
      queue['request'] != worker['request'] ||
      queue['job'] != 'job-${execution['id']}' ||
      queue['job'] != worker['job'])
    return false;
  if (queue['version'] != 1) {
    return worker['result'] == 'unsupported-version' &&
        execution['status'] == 503 &&
        !await File('$dir/output').exists();
  }
  final output = await read('output');
  return worker['result'] == 'completed' &&
      execution['status'] == 200 &&
      output['job'] == queue['job'] &&
      output['request'] == queue['request'] &&
      output['ready'] == true;
});
