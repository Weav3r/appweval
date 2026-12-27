// One trusted browser fixture only. Do not run arbitrary checkouts with a driver.
import 'dart:io';
import 'package:appweval/src/config.dart';
import 'package:appweval/src/diagnostics.dart';
import 'package:appweval/src/sandbox.dart';

Future<void> main(List<String> options) async {
  if (options.isNotEmpty &&
      (options.length != 1 || options.single != '--fail-retry')) {
    throw ArgumentError('Only --fail-retry is supported');
  }
  final spec = loadConfig(
    'examples/task-board.yaml',
    execution: true,
  )['board']!;
  final check = inspectPackage(Directory.current.path, spec);
  if (check['outcome'] != 'passed')
    throw StateError('Restore the pinned Task board example first');
  final sandbox = Sandbox(spec, check);
  final args = sandbox.args.take(sandbox.args.indexOf('--chdir'));
  final sdk = check['sdk'];
  final result = await Process.run('/usr/bin/timeout', [
    '180',
    '/usr/bin/bwrap',
    ...args,
    '--ro-bind',
    '/etc/fonts',
    '/etc/fonts',
    '--ro-bind',
    File('templates/flutter/web_smoke.dart').absolute.path,
    '/work/probe.dart',
    '--ro-bind',
    File('test/web_smoke.mjs').absolute.path,
    '/driver.mjs',
    '--chdir',
    '/work',
    '--',
    '/usr/bin/bash',
    '-ec',
    r'''
mkdir web
printf '%s' '<!doctype html><html><head><meta charset="utf-8"></head><body><script src="flutter_bootstrap.js" async></script></body></html>' >web/index.html
"$1" "$2" build web --no-pub --no-web-resources-cdn --no-wasm-dry-run --target probe.dart >/tmp/build.log 2>&1 || exit 20
exec /usr/bin/node /driver.mjs "$3"
''',
    'web',
    '$sdk/bin/cache/dart-sdk/bin/dart',
    '$sdk/bin/cache/flutter_tools.snapshot',
    options.isEmpty ? 'recover' : 'fail-retry',
  ], includeParentEnvironment: false);
  const source = 'Flutter web / Chromium / synthetic loopback';
  if (result.exitCode != 0) {
    final stage =
        const {
          20: 'web build',
          21: 'driver',
          22: 'session',
          23: 'navigation',
          24: 'first frame',
          25: 'outage',
          26: 'retry',
          30: 'Flutter error',
          31: 'viewport',
          124: 'timeout',
        }[result.exitCode] ??
        'infrastructure';
    stderr.writeln('FAIL: $source ($stage)');
    exitCode = [24, 25, 26, 30, 31].contains(result.exitCode) ? 1 : 3;
    return;
  }
  stdout.writeln('PASS: $source, 360x800 and 1280x800, HTTP 503 then 204');
}
