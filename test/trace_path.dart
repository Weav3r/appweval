// Explicit offline contract test. Never invoked by journey run or verify.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/config.dart';
import 'package:appweval/src/diagnostics.dart';
import 'package:appweval/src/evidence.dart';
import 'package:appweval/src/runner.dart';
import 'package:appweval/src/sandbox.dart';
import '../bin/appweval.dart' show checkout;

Future<void> main(List<String> args) async {
  try {
    final selected = await checkout(args.single);
    final root = selected['root']!;
    final config = File(
      '$root/.appweval/config.yaml',
    ).resolveSymbolicLinksSync();
    final spec = {
      ...loadConfig(config, execution: true)['client']!,
      'tests': ['integration_test/trace_path_test.dart'],
    };
    if (spec['linked'] == true || spec['runner'] != 'flutter')
      throw StateError('Unsupported client');
    final check = inspectPackage(root, spec);
    if (check['outcome'] != 'passed') throw StateError('Client unavailable');
    for (final name in [
      'trace_path_test',
      'journey_request',
      'journey_actions',
    ]) {
      if (readSmall('${check['root']}/integration_test/$name.dart') !=
          readSmall('templates/flutter/$name.dart')) {
        throw StateError('Expected the reviewed fixture');
      }
    }
    final store = Evidence(root, config, null);
    for (final mode in ['fault', 'clean']) {
      final sandbox = Sandbox(spec, check, journey: true);
      final id = store.begin();
      final run = <String, Object>{
        'id': id,
        'version': 1,
        'revision': selected['revision']!,
        'profile': 'offline',
        'scenario': 'trace_path',
        'mode': mode,
        'checks': [],
        'outcome': 'interrupted',
        'cleanup': 'unknown',
        'repeat': 'dart test/trace_path.dart CHECKOUT',
      };
      store.save(run);
      final result = await paired(sandbox, id, mode);
      run['checks'] = [result];
      run['outcome'] = result['outcome']!;
      run['cleanup'] = 'sandboxes exited';
      store.save(run, finalReport: true);
      stdout.writeln(
        jsonEncode({
          'mode': mode,
          'id': id,
          'outcome': result['outcome'],
          'backend': result['backend'],
          'reason': result['reason'],
        }),
      );
      if (result['backend'] == null ||
          result['outcome'] != (mode == 'fault' ? 'failed' : 'passed') ||
          (mode == 'fault' && result['reason'] != 'UI step 2 (wait): missing'))
        throw StateError('Unexpected outcome');
    }
  } catch (_) {
    stderr.writeln(
      'Paired check incomplete. Check the client, fixture builds and sandbox prerequisites.',
    );
    exitCode = 3;
  }
}

Future<Map<String, Object>> paired(
  Sandbox sandbox,
  String id,
  String mode,
) async {
  final dir = await Directory.systemTemp.createTemp('trace-pair-');
  final runner = Runner();
  Process? backend;
  final signals = [
    for (final s in [ProcessSignal.sigterm, ProcessSignal.sigint])
      s.watch().listen((_) {
        runner.cancel();
        backend?.kill(ProcessSignal.sigkill);
      }),
  ];
  try {
    final pipes = <String>[];
    for (final name in ['request', 'reply']) {
      final path = '${dir.path}/$name';
      if ((await Process.run('/usr/bin/mkfifo', [
            '-m',
            '600',
            path,
          ])).exitCode !=
          0)
        throw StateError('FIFO unavailable');
      pipes.addAll(['--ro-bind', path, '/tmp/$name']);
    }
    sandbox.args.insertAll(sandbox.args.indexOf('--chdir'), pipes);
    sandbox.args.insert(
      sandbox.args.length - 1,
      '--dart-define=APPWEVAL_PAIRED=true',
    );
    final sources = {
      for (final part in [
        'server.mjs',
        'package.json',
        'public',
        'archive.mjs',
      ])
        '../appwlocal/$part': '/dashboard/$part',
      'test/trace_backend.mjs': '/backend.mjs',
      '.dart_tool/trace-enqueue': '/enqueue',
      '.dart_tool/trace-worker': '/worker',
    };
    final child = backend = await Process.start('/usr/bin/bwrap', [
      '--unshare-all',
      '--die-with-parent',
      '--new-session',
      '--clearenv',
      '--ro-bind',
      '/usr',
      '/usr',
      '--symlink',
      'usr/bin',
      '/bin',
      '--symlink',
      'usr/lib',
      '/lib',
      '--symlink',
      'usr/lib',
      '/lib64',
      '--proc',
      '/proc',
      '--dev',
      '/dev',
      '--tmpfs',
      '/tmp',
      '--dir',
      '/tmp/home',
      '--setenv',
      'HOME',
      '/tmp/home',
      for (final e in sources.entries) ...[
        '--ro-bind',
        File(e.key).resolveSymbolicLinksSync(),
        e.value,
      ],
      ...pipes,
      '--chdir',
      '/tmp',
      '--',
      '/usr/bin/node',
      '/backend.mjs',
      id,
      mode,
    ], includeParentEnvironment: false);
    unawaited(child.stdin.close());
    final output = child.stdout.expand((chunk) => chunk).take(128).toList();
    final errors = child.stderr.drain<void>();
    unawaited(
      child.exitCode.then((code) {
        if (code != 0) runner.cancel();
      }),
    );
    final result = await runner.run(
      sandbox,
      const Duration(seconds: 120),
      traceRun: id,
    );
    final code = await child.exitCode.timeout(
      const Duration(seconds: 4),
      onTimeout: () {
        child.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    await errors;
    final receipt = RegExp(
      r'^(\d{16}-[0-9a-f]{12}\.1):([1-9][0-9]{0,14}):202:(unconfirmed|completed)\n$',
    ).firstMatch(ascii.decode(await output));
    final trace = result['timeline'] as Map;
    final events = trace['events'] as List;
    final linked = events.where(
      (e) =>
          e['kind'] == 'request' &&
          e['status'] == 'http-202' &&
          e['number'] == 1 &&
          e['tapStep'] == 1 &&
          e['link'] == 'echoed-id',
    );
    final ok =
        code == 0 &&
        receipt != null &&
        receipt[1] == '$id.1' &&
        receipt[3] == (mode == 'fault' ? 'unconfirmed' : 'completed') &&
        linked.length == 1 &&
        events.where((e) => e['kind'] == 'request').length == 2 &&
        events.where((e) => e['kind'] == 'test').length == 1 &&
        events.any(
          (e) =>
              e['kind'] == 'ui' &&
              e['name'] == 'tap' &&
              e['number'] == 1 &&
              e['status'] == 'passed',
        ) &&
        events.any(
          (e) =>
              e['kind'] == 'ui' &&
              e['name'] == 'wait' &&
              e['number'] == 2 &&
              e['status'] == (mode == 'fault' ? 'failed' : 'passed'),
        ) &&
        !trace.containsKey('invalidMarkers') &&
        !trace.containsKey('truncated') &&
        !trace.containsKey('unfinished');
    return {
      'suite': 'client',
      'inputs': sandbox.fingerprint,
      ...result,
      if (!ok) 'outcome': 'error',
      if (ok)
        'backend': {
          'source': 'isolated-fixture',
          'request': 1,
          'executionId': int.parse(receipt[2]!),
          'archive': 'matched',
          'audit': 'matched',
          'attempt': 'matched',
          'output': 'verified',
          'settlement': receipt[3]!,
          if (mode == 'fault') 'cause': 'status-write-failed',
        },
    };
  } finally {
    backend?.kill(ProcessSignal.sigkill);
    await backend?.exitCode;
    for (final subscription in signals) {
      await subscription.cancel();
    }
    await dir.delete(recursive: true);
  }
}
