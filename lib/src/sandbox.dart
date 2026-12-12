import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'config.dart';
import 'diagnostics.dart';

// Only these inputs enter /work. Everything created in the sandbox is tmpfs.
class Sandbox {
  final List<String> args = [
    '--unshare-all',
    '--die-with-parent',
    '--new-session',
    '--clearenv',
    '--ro-bind',
    '/usr',
    '/usr',
    '--symlink',
    'usr/lib',
    '/lib',
    '--symlink',
    'usr/lib',
    '/lib64',
    '--symlink',
    'usr/bin',
    '/bin',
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
    '--setenv',
    'PATH',
    '/usr/bin',
    '--setenv',
    'CI',
    'true',
    '--setenv',
    'DART_SUPPRESS_ANALYTICS',
    'true',
    '--setenv',
    'FLUTTER_SUPPRESS_ANALYTICS',
    'true',
  ];
  final command = <String>[];
  final _hashes = <String>[];
  String get fingerprint =>
      sha256.convert(utf8.encode(jsonEncode(_hashes..sort()))).toString();

  void _bind(String source, String target) =>
      args.addAll(['--ro-bind', source, target]);

  void _input(String base, String path, {bool optional = false}) {
    final src = local(base, path);
    final type = FileSystemEntity.typeSync(src, followLinks: false);
    if (optional && type == FileSystemEntityType.notFound) return;
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.directory) {
      block('Missing or unsafe suite input');
    }
    final entries = type == FileSystemEntityType.directory
        ? Directory(src).listSync(recursive: true, followLinks: false)
        : [File(src)];
    for (final entry in entries) {
      final name = entry.path.substring(base.length + 1);
      if (entry is Directory) continue;
      if (entry is! File ||
          !FileSystemEntity.isFileSync(entry.path) ||
          RegExp(
            r'(^|/)(\.|credentials|secrets)|\.(pem|key|p12|jks|log)$',
            caseSensitive: false,
          ).hasMatch(name.replaceFirst(RegExp(r'^\.dart_tool/'), ''))) {
        block('Unsafe file in suite inputs');
      }
      if (entry.lengthSync() > 32 * 1024 * 1024) block('Oversized suite input');
      _hashes.add('$name:${sha256.convert(entry.readAsBytesSync())}');
    }
    _bind(src, '/work/$path');
  }

  Sandbox(Map spec, Map check, {String? define, bool analyze = false}) {
    if (!executable('/usr/bin/bwrap'))
      block('Bubblewrap required for offline execution');
    final base = check['root'] as String;
    final sdk = check['sdk'] as String;
    final runner = spec['runner'];
    final tests = paths(spec['tests']);
    if (Directory(sdk).resolveSymbolicLinksSync() != sdk)
      block('Expected a canonical installed SDK');
    _bind(sdk, sdk);
    if (Directory('$sdk/.git').existsSync()) {
      args.addAll(['--tmpfs', '$sdk/.git']);
    }
    if (runner == 'go') {
      if (analyze) block('Go analysis is not supported');
      _input(base, 'go.mod');
      _input(base, 'go.sum', optional: true);
      final files =
          Directory(base)
              .listSync(followLinks: false)
              .map((f) => f.path.split('/').last)
              .where((n) => n.endsWith('.go') && !n.endsWith('_test.go'))
              .toList()
            ..sort();
      for (final file in [...files, ...tests]) {
        _input(base, relative(file));
      }
      args.addAll([
        '--setenv',
        'GOPROXY',
        'off',
        '--setenv',
        'GOTOOLCHAIN',
        'local',
        '--setenv',
        'CGO_ENABLED',
        '0',
      ]);
      command.addAll([
        '$sdk/bin/go',
        'test',
        '-json',
        '-mod=readonly',
        '.', // Only explicitly selected test files are mounted. Honor build tags.
      ]);
    } else {
      final cache = '${Platform.environment['HOME']}/.pub-cache';
      if (FileSystemEntity.isLinkSync(cache))
        block('Expected canonical Pub cache');
      final hosted = '$cache/hosted/pub.dev';
      if (Directory(hosted).resolveSymbolicLinksSync() != hosted)
        block('Expected canonical Pub cache');
      _bind(hosted, hosted);
      args.addAll([
        '--setenv',
        'PUB_CACHE',
        cache,
        '--setenv',
        'FLUTTER_ROOT',
        sdk,
        '--setenv',
        'FLUTTER_ALREADY_LOCKED',
        'true',
      ]);
      for (final path in [
        'lib',
        'test',
        'pubspec.yaml',
        'pubspec.lock',
        '.dart_tool/package_config.json',
      ]) {
        _input(base, path);
      }
      for (final path in [
        'assets',
        '.dart_tool/package_graph.json',
        'analysis_options.yaml',
      ]) {
        _input(base, path, optional: true);
      }
      for (final dep in paths(spec['dependencies'] ?? const [])) {
        _input(base, '$dep/lib');
        _input(base, '$dep/pubspec.yaml');
      }
      String? testRunner;
      for (final item
          in metadata('$base/.dart_tool/package_config.json')['packages']
              as List) {
        if (item is! Map || item['rootUri'] is! String)
          block('Malformed package metadata');
        final uri = item['rootUri'] as String;
        if (uri.startsWith('file://$cache/git/')) {
          final name = uri
              .substring('file://$cache/git/'.length)
              .replaceFirst(RegExp(r'/$'), '');
          if (!RegExp(r'^[a-zA-Z0-9_.-]+-[a-f0-9]{40}$').hasMatch(name))
            block('Unsupported cached dependency');
          for (final file in ['lib', 'pubspec.yaml']) {
            final source = local(cache, 'git/$name/$file');
            _bind(source, source);
          }
        }
        if (item['name'] == 'test' && uri.startsWith('file://$hosted/test-')) {
          final version = uri.substring('file://$hosted/test-'.length);
          if (RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version))
            testRunner = '$hosted/test-$version/bin/test.dart';
        }
      }
      command.add('$sdk/bin/cache/dart-sdk/bin/dart');
      if (analyze) {
        command.addAll(['analyze', 'lib', 'test']);
      } else if (runner == 'flutter') {
        // Newer Flutter tools refresh stamp files even with --no-pub. Keep
        // those writes in the sandbox, never in the shared FVM installation.
        args.addAll([
          '--overlay-src',
          '$sdk/bin/cache',
          '--tmp-overlay',
          '$sdk/bin/cache',
        ]);
        command.addAll([
          '$sdk/bin/cache/flutter_tools.snapshot',
          'test',
          '--no-pub',
          '--machine',
          if (define != null) '--dart-define=$define',
          ...tests,
        ]);
      } else {
        if (testRunner == null || !File(testRunner).existsSync())
          block('Missing restored Dart test runner');
        command.addAll([
          '--packages=.dart_tool/package_config.json',
          testRunner,
          '--reporter=json',
          ...tests,
        ]);
      }
    }
    args.addAll(['--chdir', '/work', '--', ...command]);
  }
}
