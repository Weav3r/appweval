import 'dart:convert';
import 'dart:io';
import 'config.dart';

Map metadata(String path) {
  try {
    final data = jsonDecode(readSmall(path, limit: 2 * 1024 * 1024));
    if (data is Map) return data;
  } on FormatException {
    // Never echo raw metadata.
  }
  return const {};
}

Map<String, Object> draft(String root) {
  final pin = metadata(local(root, '.fvmrc'))['flutter'];
  final dart = metadata(
    local(root, '.dart_tool/package_config.json'),
  )['generatorVersion'];
  return {
    'version': 1,
    'profiles': {
      'offline': ['inspect'],
    },
    'packages': {
      'app': {
        'root': '.',
        'runner': version(pin) ? 'flutter' : 'dart',
        if (version(pin) && version(dart)) ...{'flutter': pin, 'dart': dart},
        'tests': <String>[],
      },
    },
  };
}

bool executable(String path) =>
    FileSystemEntity.isFileSync(path) &&
    FileStat.statSync(path).mode & 0x49 != 0;

Map<String, Object> inspectPackage(String base, Map spec) {
  final root = local(base, spec['root']);
  final issues = <String>[];
  if (spec['runner'] == 'go') {
    final sdk =
        '${Platform.environment['HOME']}/.local/share/mise/installs/go/${spec['go']}';
    final tests = paths(spec['tests'] ?? const []);
    if (!executable('$sdk/bin/go') ||
        !File('$sdk/VERSION').existsSync() ||
        readSmall('$sdk/VERSION').split('\n').first != 'go${spec['go']}')
      issues.add('Missing exact Go installation');
    for (final path in ['go.mod', ...tests]) {
      if (!File(local(root, path)).existsSync()) issues.add('Missing $path');
    }
    return {
      'root': root,
      'runner': 'go',
      'sdk': sdk,
      'go': spec['go'],
      'tests': tests,
      'blockers': issues,
      'outcome': issues.isEmpty ? 'passed' : 'blocked',
    };
  }
  final flutter = spec['flutter'];
  final dart = spec['dart'];
  final client = spec['runner'] == 'flutter';
  final tests = paths(spec['tests'] ?? const []);
  final generated = paths(spec['generated'] ?? const []);
  for (final path in [
    'pubspec.yaml',
    'pubspec.lock',
    ...generated,
    ...tests,
    if (spec['entrypoint'] != null) spec['entrypoint'],
  ]) {
    final file = local(root, path);
    if (!FileSystemEntity.isFileSync(file) || File(file).lengthSync() == 0) {
      issues.add('Missing or empty $path');
    }
  }
  final restored = metadata(local(root, '.dart_tool/package_config.json'));
  if (restored['configVersion'] != 2 ||
      restored['packages'] is! List ||
      (restored['packages'] as List).isEmpty) {
    issues.add('Missing or invalid restored package metadata');
  } else if (dart != null &&
      (restored['generatorVersion'] != dart ||
          (client && restored['flutterVersion'] != flutter))) {
    issues.add('Restored packages use a different SDK');
  }
  final home = Platform.environment['HOME'];
  final sdk = '$home/fvm/versions/$flutter';
  if (flutter == null) {
    issues.add('No exact Flutter and Dart SDK pair configured');
  } else if (home == null || !home.startsWith('/')) {
    issues.add('No absolute home directory for FVM');
  } else {
    if (client) {
      if (metadata(local(root, '.fvmrc'))['flutter'] != flutter) {
        issues.add('FVM pin mismatch');
      }
      final link = Link(local(root, '.fvm') + '/flutter_sdk');
      if (!link.existsSync() ||
          !Directory(sdk).existsSync() ||
          !Directory(link.path).existsSync() ||
          Directory(link.path).resolveSymbolicLinksSync() !=
              Directory(sdk).resolveSymbolicLinksSync()) {
        issues.add('Missing, stale or mismatched FVM link');
      }
      if (!executable('$sdk/bin/flutter') || !executable('/usr/bin/fvm')) {
        issues.add('Flutter or FVM unavailable');
      }
    }
    final dartRoot = '$sdk/bin/cache/dart-sdk';
    if (metadata('$sdk/bin/cache/flutter.version.json')['frameworkVersion'] !=
            flutter ||
        !File('$dartRoot/version').existsSync() ||
        readSmall('$dartRoot/version').trim() != dart ||
        !executable('$dartRoot/bin/dart')) {
      issues.add('Installed SDK missing or mismatched');
    }
  }
  return {
    'root': root,
    'runner': spec['runner'],
    if (flutter != null) ...{'flutter': flutter, 'dart': dart, 'sdk': sdk},
    if (version(restored['generatorVersion']))
      'restoredDart': restored['generatorVersion'],
    if (version(restored['flutterVersion']))
      'restoredFlutter': restored['flutterVersion'],
    if (spec['entrypoint'] != null)
      'entrypoint': local(root, spec['entrypoint']),
    'tests': tests,
    'blockers': issues,
    'outcome': issues.isEmpty ? 'passed' : 'blocked',
  };
}

// Local hints only. Never launch adb, Flutter, a dashboard or a network probe.
Map optionalChecks(String? runner) {
  bool? listening;
  try {
    listening = ['/proc/net/tcp', '/proc/net/tcp6'].any(
      (path) => File(path).readAsLinesSync().any((line) {
        final columns = line.trim().split(RegExp(r'\s+'));
        return columns.length > 3 &&
            columns[1].endsWith(':${4173.toRadixString(16).toUpperCase()}') &&
            columns[3] == '0A';
      }),
    );
  } on FileSystemException {
    listening = null;
  }
  final env = Platform.environment;
  return {
    'appwlocalSource': runner == null
        ? 'not selected'
        : File('$runner/server.mjs').existsSync()
        ? 'present'
        : 'missing',
    'port4173Listening': listening,
    'adbInstalled': executable('/usr/bin/adb'),
    'displayConfigured': [
      'DISPLAY',
      'WAYLAND_DISPLAY',
    ].any((key) => env[key]?.isNotEmpty == true),
    'device': 'blocked: no verified isolated device',
    'fixtures':
        'blocked: no trusted target, project allowlist or ownership proof',
  };
}
