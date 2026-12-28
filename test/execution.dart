import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/changes.dart';
import 'package:appweval/src/runner.dart';

void check(bool ok, String reason) {
  if (!ok) throw StateError(reason);
}

Future<void> main(List<String> args) async {
  final tmp = Directory.systemTemp.createTempSync('appweval-run-');
  try {
    await exercise(tmp.path, args);
  } finally {
    tmp.deleteSync(recursive: true);
  }
  stdout.writeln(
    'PASS: changed files, sandbox, outcomes, journals, retries and cancellation',
  );
}

Future<void> exercise(String home, List<String> args) async {
  final tree = '$home/repo';
  final env = {
    'HOME': home,
    'PATH': '/usr/bin:/bin',
    'DART_SUPPRESS_ANALYTICS': 'true',
    'GIT_CONFIG_NOSYSTEM': '1',
    'APPWRITE_API_KEY': 'secret-canary',
  };
  File put(String path, String text) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
  void git(List<String> cmd) {
    final result = Process.runSync(
      '/usr/bin/git',
      ['-c', 'user.name=Demo', '-c', 'user.email=test@example.invalid', ...cmd],
      workingDirectory: tree,
      environment: env,
      includeParentEnvironment: false,
    );
    check(result.exitCode == 0, 'fixture Git command failed');
  }

  final source = put('$tree/lib/app.dart', 'original');
  put('$tree/test/a_test.dart', 'fake');
  git(['init', '-q', '-b', 'main']);
  git(['add', '.']);
  git(['commit', '-qm', 'base']);
  put('$tree/committed', 'commit');
  git(['add', '.']);
  git(['commit', '-qm', 'feature']);
  put('$tree/staged', 'stage');
  git(['add', 'staged']);
  source.writeAsStringSync('dirty');
  put('$tree/untracked', 'new');
  final changes = await changedFiles(tree, 'HEAD^');
  check(
    changes.length == 4 &&
        changes.containsAll([
          'committed',
          'staged',
          'lib/app.dart',
          'untracked',
        ]),
    'missing changes',
  );
  final mappings = {
    'a': {
      'changes': ['lib', 'shared'],
    },
    'b': {
      'changes': ['backend', 'shared'],
    },
  };
  check(affected(mappings, {'lib/app.dart'}).single == 'a', 'narrow');
  for (final files in [
    <String>{},
    {'shared/api'},
    {'unknown'},
    {'lib/file', 'unknown'},
  ]) {
    check(affected(mappings, files).length == 2, 'conservative selection');
  }
  final sdk = '$home/fvm/versions/3.41.0';
  put('$sdk/bin/cache/flutter.version.json', '{"frameworkVersion":"3.41.0"}');
  put('$sdk/bin/cache/dart-sdk/version', '3.11.0');
  final fake = put('$sdk/bin/cache/dart-sdk/bin/dart', '');
  Process.runSync('/usr/bin/chmod', ['700', fake.path]);
  final pkg = '$home/.pub-cache/hosted/pub.dev/test-1.0.0';
  put('$pkg/bin/test.dart', 'stub');
  put('$tree/pubspec.yaml', 'name: demo');
  put('$tree/pubspec.lock', 'packages: {}');
  put('$tree/.env', 'secret-canary');
  put('$tree/.dart_tool/private.txt', 'secret-canary');
  put(
    '$tree/.dart_tool/package_config.json',
    jsonEncode({
      'configVersion': 2,
      'generatorVersion': '3.11.0',
      'packages': [
        {'name': 'test', 'rootUri': 'file://$pkg'},
      ],
    }),
  );
  put('$tree/.appweval/config.yaml', '''version: 1
profiles: {offline: [inspect, test]}
packages:
  sample: {root: ., runner: dart, dart: 3.11.0, flutter: 3.41.0, tests: [test/a_test.dart]}
''');
  void script(String body) => fake.writeAsStringSync('''#!/bin/sh
set -e
[ -z "\${APPWRITE_API_KEY:-}" ]
[ ! -e /work/.env ] && [ ! -e /work/.dart_tool/private.txt ] && [ ! -e "$tree/.env" ] || exit 44
[ ! -w lib/app.dart ] || exit 45
[ ! -e /proc/net/route ] || [ "\$(wc -l </proc/net/route)" -eq 1 ] || exit 46
echo secret-canary >&2
echo 'noise secret-canary'
$body
''');
  Future<Map> cli(List<String> cmd, int code, {bool cancel = false}) async {
    final child = await Process.start(
      args.isEmpty ? Platform.resolvedExecutable : args.single,
      [if (args.isEmpty) 'bin/appweval.dart', ...cmd, '--worktree', tree],
      environment: env,
      includeParentEnvironment: false,
    );
    final out = child.stdout.transform(utf8.decoder).join();
    final errors = child.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          check(!line.contains('secret-canary'), 'stderr leak');
          if (cancel && line.startsWith('sample ('))
            Timer(
              const Duration(milliseconds: 200),
              () => child.kill(ProcessSignal.sigint),
            );
        });
    final exit = await child.exitCode.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        child.kill(ProcessSignal.sigkill);
        throw StateError('hung child');
      },
    );
    await errors.cancel();
    final text = await out;
    check(
      exit == code && !text.contains('secret-canary'),
      'unexpected result $cmd: $exit $text',
    );
    return jsonDecode(text) as Map;
  }

  const done = 'echo \'{"type":"done","success":true}\'';
  const pass =
      'echo \'{"type":"testDone","hidden":false,"skipped":false,"result":"success"}\'';
  await cli(['inspect', '--last'], 2);
  final unavailable = await cli(['inspect', '--last', '--summary'], 2);
  check(
    unavailable.length == 2 && unavailable['outcome'] == 'blocked',
    'summary leaked lookup details',
  );
  await cli(['plan', '--suite', 'unmapped'], 2);
  await cli(['plan', '--changed', '--base', 'HEAD^'], 0);
  check(
    !Directory('$home/.local/state/appweval').existsSync(),
    'read-only command created state',
  );
  final link = Link('$tree/lib/escape.dart')..createSync('$tree/.env');
  await cli(['verify'], 2);
  link.deleteSync();
  script('exit 3');
  final pinned =
      (await cli(['plan', '--suite', 'sample'], 0))['planId'] as String;
  final savedSource = source.readAsStringSync();
  source.writeAsStringSync('changed after approval');
  final drift = await cli([
    'verify',
    '--suite',
    'sample',
    '--require-plan',
    pinned,
  ], 2);
  check(!drift.containsKey('run'), 'changed plan started a run');
  source.writeAsStringSync(savedSource);
  await cli(['verify', '--analyze', '--require-plan', pinned], 2);
  await cli(['verify', '--analyze'], 1);
  script(done);
  await cli(['verify'], 2);
  script(
    'echo \'{"type":"testDone","hidden":false,"skipped":true,"result":"success"}\'\n$done',
  );
  await cli(['verify'], 2);
  script(
    'echo \'{"type":"error","isFailure":true,"error":"secret-canary"}\'\necho \'{"type":"testDone","result":"failure"}\'\nexit 1',
  );
  final failed = await cli(['verify', '--changed'], 1);
  final first = File('${failed['evidence']}/run.json');
  final before = first.readAsStringSync();
  final expired = '${first.parent.parent.path}/1000000000000000-000000000000';
  for (final file in ['run.json', 'synthetic.png', 'synthetic.png.tmp']) {
    put(
      '$expired/$file',
      'expired',
    ).setLastModifiedSync(DateTime.now().subtract(const Duration(days: 8)));
  }
  check((first.statSync().mode & 0x1ff) == 0x180, 'report permissions');
  final config = File('$tree/.appweval/config.yaml');
  final original = config.readAsStringSync();
  config.writeAsStringSync('$original\n# changed');
  await cli(['rerun', '--failed'], 2);
  config.writeAsStringSync(original);
  script('$pass\n$done');
  final retry = await cli(['rerun', '--failed'], 0);
  check(!Directory(expired).existsSync(), 'expired capture retained');
  check(
    retry['run']['parent'] == failed['run']['id'] &&
        first.readAsStringSync() == before,
    'first failure overwritten',
  );
  final previousId = failed['run']['id'] as String;
  final previous = await cli(['inspect', '--run', previousId], 1);
  check(previous['run']['id'] == previousId, 'wrong historical run');
  final summary = await cli(['inspect', '--summary', '--run', previousId], 1);
  check(
    summary['id'] == previousId &&
        summary['outcome'] == 'failed' &&
        summary['cleanup'] == 'sandbox exited' &&
        summary['checks'].single['outcome'] == 'failed' &&
        summary['checks'].single['failed'] == 1 &&
        summary['checks'].single['mode'] == 'tests' &&
        summary['checks'].single['runner'] == 'dart' &&
        summary['checks'].single['topic'].length == 64 &&
        summary.length == 7 &&
        !jsonEncode(summary).contains(tree),
    'unsafe failure summary',
  );
  final journal = jsonDecode(before);
  journal['cleanup'] = 'secret-canary';
  journal['define'] = 'secret-canary';
  journal['checks'] = [
    {
      'outcome': 'secret-canary',
      'reason': 'secret-canary',
      'runner': 'secret-canary',
      'suite': 'secret-canary',
      'durationMs': 'secret-canary',
      'passed': -1,
      'timeline': {
        'firstFailed': 3,
        'events': [
          'secret-canary',
          {
            'kind': 'ui',
            'number': 1,
            'name': 'secret-canary',
            'status': 'started',
          },
          {
            'kind': 'ui',
            'number': 2,
            'name': 'wait',
            'status': 'failed',
            'value': 'secret-canary',
          },
        ],
      },
    },
  ];
  first.writeAsStringSync(jsonEncode(journal));
  final masked = await cli(['inspect', '--run', previousId, '--summary'], 1);
  journal['scenario'] = 'example';
  final backend = {
    'source': 'isolated-fixture',
    'executionId': 1,
    'archive': 'matched',
    'audit': 'matched',
    'attempt': 'matched',
    'output': 'verified',
    'settlement': 'unconfirmed',
  };
  journal['checks'].single['backend'] = backend;
  for (final attempt in ['matched', 'unknown']) {
    backend['attempt'] = attempt;
    first.writeAsStringSync(jsonEncode(journal));
    final summary = await cli(['inspect', '--run', previousId, '--summary'], 1);
    check(
      (summary['checks'].single['paired'] == true) == (attempt == 'matched'),
      'unverified local execution',
    );
  }
  first.writeAsStringSync(before);
  check(
    masked['cleanup'] == 'unknown' &&
        masked['checks'].single['outcome'] == 'unknown' &&
        masked['checks'].single['firstFailedEvent'] == 3 &&
        masked['checks'].single['action']['name'] == 'wait' &&
        !masked['checks'].single.containsKey('passed') &&
        masked['checks'].single['topic'] != summary['checks'].single['topic'],
    'summary allowed free-form fields',
  );
  await cli(['inspect'], 2);
  await cli(['inspect', '--last', '--run', previousId], 2);
  await cli(['inspect', '--run', '../$previousId'], 2);
  await cli(['inspect', '--run', '1000000000000000-000000000000'], 2);
  final dir = retry['evidence'];
  put('$dir/run.json.tmp', 'partial');
  check(
    (await cli(['inspect', '--last'], 0))['run']['id'] == retry['run']['id'],
    'partial write visible',
  );
  script('head -c 18000000 /dev/zero');
  final noisy = await cli(['verify'], 3);
  check(
    noisy['run']['checks'].single['reason'] == 'output limit exceeded',
    'output limit',
  );
  script('$pass\nsleep 60 & wait');
  final stalled = cli(['verify', '--timeout', '4'], 3);
  var observed = false;
  for (var i = 0; i < 15 && !observed; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 160));
    final snapshot = await cli(['inspect', '--last', '--summary'], 3);
    final current = snapshot['checks'].single;
    observed =
        snapshot['outcome'] == 'interrupted' &&
        current['outcome'] == 'running' &&
        current['passed'] == 1;
  }
  final timeout = await stalled;
  check(observed, 'missing progress before timeout');
  check(timeout['run']['checks'].single['reason'] == 'timeout', 'timeout');
  await cli(['verify'], 130, cancel: true);
  const journeys = '''version: 1
profiles: {offline: [inspect, test]}
packages:
  client:
    root: .
    runner: flutter
    flutter: 3.41.0
    dart: 3.11.0
    journeys: {sign-in: integration_test/auth/login_test.dart}
  secondary: {root: lib, runner: flutter}
''';
  config.writeAsStringSync(journeys);
  put('$tree/integration_test/auth/login_test.dart', 'integration test');
  put('$tree/integration_test/helpers.dart', 'helper');
  put(
    '$tree/lib/integration_test/sign-in_test.dart',
    'another integration test',
  );
  const debug = [
    'journey',
    'debug',
    '--package',
    'client',
    '--scenario',
    'sign-in',
  ];
  final missing = await cli(debug, 2);
  check(!missing.containsKey('run'), 'Missing debug companion launched');
  put('$tree/integration_test/auth/login_debug.dart', 'debug only');
  await cli([...debug, '--trace'], 2);
  await cli([...debug, '--attach', 'external'], 2);
  await cli([...debug, '--device', 'external'], 2);
  await cli([...debug, '--service-uri', 'external'], 2);
  await cli([...debug, '--capture-synthetic', 'other'], 2);
  final list = await cli(['journey', 'list'], 0);
  check(
    list['journeys'].length == 2 &&
        list['journeys'][0]['scenario'] == 'sign-in' &&
        list['journeys'][0]['debugTarget'] ==
            'integration_test/auth/login_debug.dart' &&
        !list['journeys'][1].containsKey('debugTarget'),
    'journey discovery',
  );
  config.writeAsStringSync(
    journeys.replaceFirst(
      'sign-in: integration_test/auth/login_test.dart',
      'sign-in: {test: integration_test/auth/login_test.dart, timeoutSeconds: 45, actors: {viewer: [open]}, prerequisites: [ready], assertions: [visible], teardown: [empty]}',
    ),
  );
  final detailed = await cli(['journey', 'list', '--package', 'client'], 0);
  if (detailed['journeys'].single['timeoutSeconds'] != 45 ||
      detailed['journeys'].single['declaredActors']['viewer'].single !=
          'open' ||
      detailed['journeys'].single['assertions'].single != 'visible' ||
      detailed['journeys'].single['teardown'].single != 'empty')
    throw StateError('Journey manifest not listed');
  const evaluation = ['run', 'sign-in', '--package', 'client'];
  await cli(['run'], 2);
  await cli(['run', 'sign-in'], 2);
  await cli([...evaluation, '--profile', 'live'], 2);
  await cli([...evaluation, '--origin', 'http://127.0.0.1:4173'], 2);
  final manifest = config.readAsStringSync();
  for (final invalid in [
    'missing',
    'client',
    'secondary',
    'secondary, secondary',
  ]) {
    config.writeAsStringSync(
      manifest.replaceFirst(
        'timeoutSeconds: 45',
        'timeoutSeconds: 45, readinessSuites: [$invalid]',
      ),
    );
    final result = await cli(evaluation, 2);
    check(!result.containsKey('run'), 'Invalid readiness selection ran');
  }
  config.writeAsStringSync(
    manifest.replaceFirst(
          'timeoutSeconds: 45',
          'timeoutSeconds: 45, readinessSuites: [backend]',
        ) +
        '  backend: {root: backend, runner: dart, flutter: 3.41.0, dart: 3.11.0, tests: [test/a_test.dart]}\n',
  );
  for (final path in [
    'pubspec.yaml',
    'pubspec.lock',
    '.dart_tool/package_config.json',
    'lib/app.dart',
    'test/a_test.dart',
  ]) {
    put('$tree/backend/$path', File('$tree/$path').readAsStringSync());
  }
  final listed = await cli(['journey', 'list', '--package', 'client'], 0);
  check(
    listed['journeys'].single['readinessSuites'].single == 'backend',
    'Readiness not listed',
  );
  final preflight = (await cli(evaluation, 2))['run'];
  final checks = preflight['checks'];
  check(
    preflight['cleanup'] == 'not required' &&
        checks.length == 2 &&
        checks.first['phase'] == 'readiness' &&
        checks.first['outcome'] == 'skipped' &&
        checks.last['phase'] == 'journey' &&
        checks.last['outcome'] == 'blocked' &&
        preflight['repeat'].startsWith('run sign-in '),
    'Partial execution on blocked preflight',
  );
  final historical = await cli([
    'inspect',
    '--run',
    preflight['id'],
    '--summary',
  ], 2);
  check(
    historical['checks'].first['mode'] == 'tests' &&
        historical['checks'].last['mode'] == 'journey',
    'Incorrect evaluation summary',
  );
  config.writeAsStringSync(manifest);
  const run = ['journey', 'run', '--scenario', 'sign-in'];
  await cli(run, 2); // Ambiguous across two packages.
  await cli(['journey', 'run', '--scenario', '../test/a_test.dart'], 2);
  await cli([...run, '--device', 'other'], 2);
  await cli(['verify', '--trace'], 2);
  await cli(['journey', 'list', '--trace'], 2);
  for (final args in [
    ['journey', 'list', '--capture-synthetic', 'badge'],
    ['verify', '--capture-synthetic', 'badge'],
    [...run, '--package', 'client', '--capture-synthetic', '../badge'],
  ]) {
    final refusal = await cli(args, 2);
    check(
      !refusal.containsKey('run'),
      'capture option must be scoped and validated',
    );
  }
  final blocked = await cli([...run, '--package', 'client'], 2);
  check(
    blocked['run']['scenario'] == 'sign-in' &&
        blocked['run']['checks'].single['test'] ==
            'integration_test/auth/login_test.dart' &&
        blocked['run']['outcome'] == 'blocked' &&
        blocked['run']['timeoutSeconds'] == 45 &&
        blocked['liveAllowed'] == false &&
        blocked['run']['checks'].single['declaredActors']['viewer'].single ==
            'open' &&
        blocked['run']['checks'].single['stages']['assertions']['visible'] ==
            'not-reported' &&
        blocked['run']['checks'].single['stages']['teardown']['empty'] ==
            'not-reported',
    'No widget fallback when Flutter is unavailable',
  );
  await cli(['rerun', '--failed'], 2);
  for (final bad in [
    'test/a_test.dart',
    'integration_test/../test/a_test.dart',
    'integration_test/missing_test.dart',
  ]) {
    config.writeAsStringSync(
      journeys.replaceFirst('integration_test/auth/login_test.dart', bad),
    );
    await cli(['journey', 'list'], 2);
  }
  config.writeAsStringSync(original);
  check(source.readAsStringSync() == 'dirty', 'checkout changed');
  for (final file in Directory(
    '$home/.local/state',
  ).listSync(recursive: true).whereType<File>()) {
    check(
      !file.readAsStringSync().contains('secret-canary'),
      'evidence leaked',
    );
  }
  final hidden = Events()
    ..line('{"type":"testDone","result":"success","hidden":true}')
    ..line('{"type":"done","success":true}');
  check(hidden.result(0)['outcome'] == 'blocked', 'hidden test counted');
}
