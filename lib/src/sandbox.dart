import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'config.dart';
import 'diagnostics.dart';
import 'synthetic_capture.dart';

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
  final bool journey;
  final bool debug;
  final JourneySpec? scenario;
  final SyntheticCapture? capture;
  final _hashes = <String>[];
  String get fingerprint =>
      sha256.convert(utf8.encode(jsonEncode(_hashes..sort()))).toString();

  void _bind(String source, String target) =>
      args.addAll(['--ro-bind', source, target]);

  void _input(
    String base,
    String path, {
    bool optional = false,
    bool stage = false,
  }) {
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
    _bind(src, stage ? '/inputs/$path' : '/work/$path');
  }

  Sandbox(
    Map spec,
    Map check, {
    String? define,
    bool analyze = false,
    this.journey = false,
    this.debug = false,
    this.scenario,
    this.capture,
  }) {
    if (!executable('/usr/bin/bwrap'))
      block('Bubblewrap required for offline execution');
    final base = check['root'] as String;
    final sdk = check['sdk'] as String;
    final runner = spec['runner'];
    final tests = paths(spec['tests']);
    if (journey &&
        (runner != 'flutter' ||
            analyze ||
            define != null ||
            tests.length != 1 ||
            !tests.single.startsWith('integration_test/') ||
            !tests.single.endsWith(debug ? '_debug.dart' : '_test.dart'))) {
      block('Expected a single Flutter integration test');
    }
    if (debug &&
        (!journey ||
            capture != null ||
            !File(local(base, tests.single)).existsSync())) {
      block('Expected a reviewed debug companion');
    }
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
        if (!journey) 'test',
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
      if (journey) {
        _input(base, 'integration_test');
        _input(base, 'test', optional: true);
        _linux(base, sdk);
      }
      String? testRunner;
      var integration = false;
      for (final item
          in metadata('$base/.dart_tool/package_config.json')['packages']
              as List) {
        if (item is! Map || item['rootUri'] is! String)
          block('Malformed package metadata');
        final uri = item['rootUri'] as String;
        if (item['name'] == 'integration_test') integration = true;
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
      if (journey && !integration)
        block('Restore Flutter integration_test first');
      final dart = '$sdk/bin/cache/dart-sdk/bin/dart';
      if (journey) {
        args.addAll(['--setenv', 'APPWEVAL_DART', dart]);
        if (capture != null)
          args.addAll(['--setenv', 'APPWEVAL_CAPTURE', capture!.name]);
      }
      command.add(dart);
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
          debug ? 'run' : 'test',
          '--no-pub',
          '--machine',
          if (journey) ...['-d', 'linux'],
          if (debug) ...[
            '--debug',
            '--dart-define=APPWEVAL_DEBUG=true',
            '--target',
          ],
          if (!debug && journey && scenario?.tracked == true)
            '--dart-define=APPWEVAL_STAGES=${scenario!.signature}',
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
    args.addAll([
      '--chdir',
      '/work',
      '--',
      if (journey) ...['/usr/bin/bash', '-ec', _desktop, 'journey'],
      ...command,
    ]);
  }

  List<String> launchArgs(String? traceRun) {
    if (traceRun == null) return args;
    if (!journey ||
        debug ||
        !RegExp(r'^\d{16}-[a-f0-9]{12}$').hasMatch(traceRun)) {
      block('Invalid journey trace request');
    }
    // The single integration test is the final Flutter positional argument.
    return [
      ...args.take(args.length - 1),
      '--dart-define=APPWEVAL_TRACE_RUN=$traceRun',
      args.last,
    ];
  }

  void _linux(String base, String sdk) {
    if (!Platform.isLinux) block('Linux required for Flutter journeys');
    // The native build calls the SDK launcher again. It needs rev-parse HEAD
    // and ls-files engine.version, not Git config, hooks or object history.
    final git = local(sdk, '.git');
    if (!Directory(git).existsSync())
      block('Expected an installed Flutter Git SDK');
    args.addAll(['--dir', '$git/objects', '--dir', '$git/refs']);
    final head = readSmall(local(git, 'HEAD')).trim();
    for (final name in [
      'HEAD',
      'index',
      if (head.startsWith('ref: refs/heads/')) relative(head.substring(5)),
    ]) {
      final path = local(git, name);
      if (File(path).existsSync()) _bind(path, path);
    }
    if (head.startsWith('ref: ') &&
        !File(local(git, relative(head.substring(5)))).existsSync()) {
      final packed = local(git, 'packed-refs');
      if (File(packed).existsSync()) _bind(packed, packed);
    }
    for (final tool in ['sway', 'cmake', 'ninja', 'clang++', 'pkg-config']) {
      if (!executable('/usr/bin/$tool')) block('Missing Linux tool: $tool');
    }
    if (!File(
      '$sdk/bin/cache/artifacts/engine/linux-x64/libflutter_linux_gtk.so',
    ).existsSync()) {
      block('Missing cached Flutter Linux engine');
    }
    if (!File(local(base, 'linux/CMakeLists.txt')).existsSync())
      block('Missing Linux desktop runner');
    for (final path in [
      'linux/CMakeLists.txt',
      'linux/flutter/CMakeLists.txt',
      'linux/runner',
    ]) {
      _input(base, path, stage: true);
    }
    for (final name in [
      'generated_plugins.cmake',
      'generated_plugin_registrant.cc',
      'generated_plugin_registrant.h',
    ]) {
      _input(base, 'linux/flutter/$name', optional: true, stage: true);
    }
    final plugins = local(base, '.flutter-plugins-dependencies');
    if (File(plugins).existsSync()) {
      _hashes.add('plugins:${sha256.convert(utf8.encode(readSmall(plugins)))}');
      _bind(plugins, '/inputs/.flutter-plugins-dependencies');
    }
  }

  // No host display, bus, sockets or writable checkout. The compositor and
  // build die with the PID namespace. Pass test paths only as argv.
  static const _desktop = r'''
cp -R /inputs/. /work/
export XDG_RUNTIME_DIR=/tmp/runtime LIBGL_ALWAYS_SOFTWARE=1 NO_AT_BRIDGE=1
mkdir -m 700 "$XDG_RUNTIME_DIR"
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
printf 'xwayland disable\noutput * mode 1280x800\n' >/tmp/display.conf
sway -c /tmp/display.conf >/tmp/display.log 2>&1 &
for i in {1..100}; do
  for socket in "$XDG_RUNTIME_DIR"/wayland-*; do
    if [[ -S $socket ]]; then
      export WAYLAND_DISPLAY=${socket##*/} GDK_BACKEND=wayland
      exec "$@"
    fi
  done
  sleep .05
done
exit 125
''';
}
