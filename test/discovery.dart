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
