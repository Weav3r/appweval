import 'dart:convert';
import 'dart:io';

// Exercise the public CLI in the detached, dirty worktree from self_test.dart.
Future<void> checkDiscovery(
  String home,
  String project,
  String tree,
  List<String> args,
) async {
  File put(String path, String text) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
  final config = '$tree/.appweval/config.yaml';
  final sdk = '$home/fvm/versions/3.24.3';
  final dart = '$sdk/bin/cache/dart-sdk';
  put('$dart/version', '3.5.3');
  put('$sdk/bin/cache/flutter.version.json', '{"frameworkVersion":"3.24.3"}');
  final fake = put('$dart/bin/dart', '#!/bin/sh\ntouch "$home/ran"\n');
  Process.runSync('chmod', ['700', fake.path]);
  put('$tree/pubspec.yaml', 'name: sample');
  put('$tree/pubspec.lock', 'packages: {}');
  put(
    '$tree/.dart_tool/package_config.json',
    '{"configVersion":2,"generatorVersion":"3.5.3","packages":[{"name":"sample"}]}',
  );
  put('$tree/lib/model.g.dart', '// fake');
  put('$tree/test/basic_test.dart', 'void main() {}');
  const valid = '''version: 1
profiles: {offline: [inspect]}
packages:
  sample:
    root: .
    runner: dart
    flutter: 3.24.3
    dart: 3.5.3
    generated: [lib/model.g.dart]
    tests: [test/basic_test.dart]
''';
  // Compare all fixture files and symlinks before and after each invocation.
  String snapshot() {
    final entries =
        Directory(home)
            .listSync(recursive: true, followLinks: false)
            .map(
              (e) => switch (e) {
                File file =>
                  '${file.path}:${base64Encode(file.readAsBytesSync())}',
                Link link => '${link.path}:${link.targetSync()}',
                _ => e.path,
              },
            )
            .toList()
          ..sort();
    return jsonEncode(entries);
  }

  Future<Map> run(List<String> command, {int code = 2, String? reason}) async {
    final before = snapshot();
    final result = await Process.run(
      args.isEmpty ? Platform.resolvedExecutable : args.single,
      [
        if (args.isEmpty) 'bin/appweval.dart',
        ...command,
        '--project',
        project,
        '--worktree',
        tree,
        '--json',
      ],
      environment: {
        'HOME': home,
        'DART_SUPPRESS_ANALYTICS': 'true',
        'APPWRITE_API_KEY': 'secret-canary',
      },
    );
    final data = jsonDecode(result.stdout) as Map;
    if (result.exitCode != code ||
        data['liveAllowed'] != false ||
        data['outcome'] != (code == 0 ? 'passed' : 'blocked') ||
        (reason != null && !result.stdout.toString().contains(reason)) ||
        result.stdout.toString().contains('secret-canary') ||
        result.stderr != '' ||
        snapshot() != before) {
      throw StateError(
        'Unexpected result or fixture mutation for $command: ${result.stdout} ${result.stderr}',
      );
    }
    return data;
  }

  const list = ['function', 'list'];
  await run(list, reason: 'No Appwrite manifest');
  final fn = {
    r'$id': 'invoice',
    'name': 'Invoice',
    'runtime': 'dart-3.11',
    'path': './service',
    'entrypoint': 'lib/main.dart',
    'commands': 'secret-canary',
  };
  final manifest = put(
    '$tree/ops/appwrite.config.json',
    jsonEncode({
      'projectId': 'secret-canary',
      'functions': [fn],
    }),
  );
  put('$tree/ops/service/lib/main.dart', 'void main() {}');
  final inventory = await run(list, code: 0);
  final found = inventory['functions'].single;
  if (inventory['manifest'] != 'ops/appwrite.config.json' ||
      found['id'] != 'invoice' ||
      found['entrypointPresent'] != true ||
      found['hasBuildCommand'] != true)
    throw StateError('Wrong function inventory');
  const plan = ['plan', '--functions'];
  const invoice = [...plan, 'invoice'];
  await run(invoice, code: 0, reason: 'offline-function-plan');
  for (final invalid in [
    'invoice,invoice',
    'invoice,',
    ',invoice',
    '../invoice',
  ]) {
    await run([...plan, invalid], reason: 'Invalid or duplicate');
  }
  await run([...plan, 'Invoice'], reason: 'Unknown function ID');
  await run([...invoice, '--suite', 'sample'], reason: 'separately');
  await run([
    'plan',
    '--manifest',
    'ops/appwrite.config.json',
  ], reason: 'with --functions');
  await run(['verify', '--functions', 'invoice']);
  final legacy = put(
    '$tree/appwrite.json',
    jsonEncode({
      'functions': [fn],
    }),
  );
  await run(list, reason: 'Multiple Appwrite');
  await run(invoice, reason: 'Multiple Appwrite');
  await run([
    ...invoice,
    '--manifest',
    'appwrite.json',
  ], reason: 'Missing source directory');
  await run([...invoice, '--manifest', 'ops/appwrite.config.json'], code: 0);
  final old = await run([...list, '--manifest', 'appwrite.json'], code: 0);
  if (old['functions'].single['sourcePresent'] != false)
    throw StateError('Wrong manifest root');
  await run([...list, '--manifest', '../appwrite.json']);
  legacy.deleteSync();
  manifest.writeAsStringSync(
    '{"includes":{"functions":"./functions.json","tables":"missing.json"}}',
  );
  final resource = put(
    '$tree/ops/functions.json',
    jsonEncode([
      fn,
      {...fn, r'$id': 'other'},
    ]),
  );
  if ((await run(list, code: 0))['functions'].length != 2)
    throw StateError('Missing included function');
  final pair = await run([...plan, 'other,invoice'], code: 0);
  if (pair['plan'].map((f) => f['id']).join(',') != 'other,invoice')
    throw StateError('Selection reordered');
  await run([
    ...invoice,
    '--origin',
    'https://example.invalid',
  ], reason: 'loopback');
  await run([
    'plan',
    '--origin',
    'http://127.0.0.1:4173',
  ], reason: 'with --functions');
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final origin = 'http://127.0.0.1:${server.port}';
  final match = [...plan, 'other,invoice', '--origin', origin];
  final row = {'id': 'invoice', 'path': './service', 'runtime': 'dart-3.11'};
  final workspace = <String, Object>{'id': '3', 'project': '$tree/ops'};
  final detail = <String, Object>{
    ...workspace,
    'logs': 'secret-canary',
    'functions': [
      row,
      {...row, 'id': 'other'},
    ],
  };
  final requests = <String>[];
  server.listen((req) async {
    requests.add('${req.method} ${req.uri}');
    req.response.write(
      jsonEncode(
        req.uri.hasQuery
            ? {'workspace': detail}
            : {
                'workspaces': [workspace],
              },
      ),
    );
    await req.response.close();
  });
  try {
    await run([...plan, 'missing', '--origin', origin]);
    final matched = await run(match, code: 0);
    if (matched['workspace'] != '3' ||
        !matched['plan'].every((f) => f['dashboardMatched'] == true) ||
        requests.join(',') != 'GET /api/state,GET /api/state?workspace=3')
      throw StateError('Unexpected dashboard plan');
    detail['projectId'] = 'secret-canary';
    await run(match, reason: 'inventory mismatch');
    detail.remove('projectId');
    detail['functions'] = [row, row];
    await run(match, reason: 'ambiguous dashboard function');
    detail['functions'] = [
      {...row, 'runtime': 'go-1.23'},
      {...row, 'id': 'other', 'path': 'other'},
    ];
    await run(match, reason: 'definition mismatch');
    detail['project'] = tree;
    await run(match, reason: 'Unexpected dashboard target');
    workspace['project'] = tree;
    await run(match, reason: 'dedicated workspace');
    if (requests.any(
      (s) => !['GET /api/state', 'GET /api/state?workspace=3'].contains(s),
    ))
      throw StateError('Unexpected dashboard request');
  } finally {
    await server.close(force: true);
  }
  resource.writeAsStringSync(
    jsonEncode([
      fn,
      {...fn, r'$id': 'other', 'entrypoint': 'missing.dart'},
    ]),
  );
  final single = await run(invoice, code: 0);
  if (single['plan'].single['id'] != 'invoice')
    throw StateError('Unexpected selection');
  final partial = await run([
    ...plan,
    'invoice,other,unknown',
  ], reason: 'Missing declared entrypoint');
  if (partial['plan'].last['blockers'].single != 'Unknown function ID')
    throw StateError('Missing blocker');
  resource.writeAsStringSync(jsonEncode([fn, fn]));
  await run(list, reason: 'duplicate');
  resource.writeAsStringSync(
    jsonEncode([
      {...fn, 'path': '../escape'},
    ]),
  );
  await run(list, reason: 'Unsafe');
  resource.deleteSync();
  Link(resource.path).createSync(manifest.path);
  await run(list, reason: 'Symlink');
  manifest.writeAsStringSync('{"includes":{"functions":"../escape.json"}}');
  await run(list, reason: 'Unsafe');
  manifest.writeAsStringSync(
    '{"functions":[],"includes":{"functions":"functions.json"}}',
  );
  await run(list, reason: 'Ambiguous');
  manifest.writeAsStringSync('{secret-canary');
  await run(list, reason: 'Invalid input');
  manifest.writeAsStringSync('{}');
  await run(list, code: 0, reason: '"functions":[]');
  manifest.deleteSync();
  put('$tree/api_config/appwrite.json', '{secret-canary');
  await run(list, reason: 'Protected legacy');
  await run(['init', '--dry-run'], code: 0, reason: 'wouldCreate');
  final external = put('$home/example.yaml', valid);
  await run(['doctor', '--config', external.path], code: 0);
  final alias = Link('$home/alias.yaml')..createSync(external.path);
  await run(['doctor', '--config', alias.path], reason: 'regular');
  final file = put(config, valid);
  await run(['init', '--dry-run'], reason: 'already exists');
  await run(['doctor'], code: 0, reason: 'basic_test.dart');
  await run(['doctor', '--config', config], reason: 'Ambiguous');
  await run(['doctor', '--profile', 'dev'], reason: 'Only offline');
  for (final invalid in [
    valid.replaceFirst('version: 1', 'version: 2'),
    valid.replaceFirst('root: .', 'root: ../escape'),
    valid.replaceFirst('lib/model.g.dart', '/absolute'),
    valid.replaceFirst('[inspect]', '[inspect, deploy]'),
    valid.replaceFirst(
      'test/basic_test.dart',
      'test/integration/live_test.dart',
    ),
    '${valid}allowlist: []',
    '${valid}targets: {client: dev, worker: production}',
    '${valid}dev: {endpoint: https://production.invalid, key: secret-canary}',
    '${valid}version: 1',
    '${valid}  duplicate: {root: ., runner: dart}',
  ]) {
    file.writeAsStringSync(invalid);
    await run(['doctor']);
  }
  file.writeAsStringSync(valid.replaceFirst('model.g.dart', 'missing.g.dart'));
  await run(['doctor'], reason: 'Missing or empty lib/missing.g.dart');
  file.writeAsStringSync(valid.replaceFirst('3.5.3', '3.5.2'));
  await run(['doctor'], reason: 'Installed SDK');
  file.writeAsStringSync(valid.replaceFirst('runner: dart', 'runner: flutter'));
  put('$tree/.fvmrc', '{"flutter":"3.24.3"}');
  Link('$tree/.fvm/flutter_sdk').createSync('$home/absent', recursive: true);
  await run(['doctor'], reason: 'stale');
  Link('$tree/escape').createSync(project);
  file.writeAsStringSync(valid.replaceFirst('root: .', 'root: escape'));
  await run(['doctor'], reason: 'Symlink');
  file.writeAsStringSync(
    '${valid}  backend: {linked: true, root: ., runner: dart, optional: true}',
  );
  await run(['doctor'], code: 0, reason: 'Select linked source');
  final linked = await run(['doctor', '--link', project], code: 0);
  if (linked['linked']['revision'] == linked['revision'])
    throw StateError('Incorrect linked revision');
}
