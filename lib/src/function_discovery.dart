import 'dart:async';
import 'dart:convert';
import 'appwlocal.dart';
import 'dart:io';
import 'changes.dart';
import 'config.dart';

final _functionId = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9._-]{0,35}$');

// Read-only. Never register a workspace or read deployment credentials.
Future<void> discoverFunctions(
  String root,
  String? selected,
  Map<String, Object> report, {
  String? ids,
  String? origin,
}) async {
  final requested = ids?.split(',');
  if (requested != null &&
      (requested.length > 512 ||
          !requested.every(_functionId.hasMatch) ||
          requested.toSet().length != requested.length)) {
    block('Invalid or duplicate function ID selection');
  }
  final names = (await gitCommand(root, [
    'ls-files',
    '--cached',
    '--others',
    '--exclude-standard',
    '-z',
    '--',
    ':(glob)**/appwrite.config.json',
    ':(glob)**/appwrite.json',
  ])).split('\x00').where((p) => p.isNotEmpty).toSet().toList()..sort();
  report['scope'] = requested == null
      ? 'offline-function-inventory'
      : 'offline-function-plan';
  if (names.isEmpty) block('No Appwrite manifest in this worktree');
  if (selected == null && names.length != 1) {
    report['manifests'] = names;
    block(
      'Multiple Appwrite manifests; select a worktree-relative --manifest PATH',
    );
  }
  final manifest = selected ?? names.single;
  if (!names.contains(manifest)) block('Select a discovered Appwrite manifest');
  final base = local(root, relative(manifest));
  final inventory = readFunctionManifest(base);
  report['manifest'] = manifest;
  if (requested == null) {
    report['functions'] = inventory.functions.values.toList();
    return;
  }
  await _plan(base, inventory, requested, origin, report);
}

typedef FunctionInventory = ({
  String text,
  Map config,
  Map<String, Map<String, Object>> functions,
});

FunctionInventory readFunctionManifest(String base) {
  if (base.endsWith('/api_config/appwrite.json'))
    block('Protected legacy manifest');
  final dir = File(base).parent.path;
  final text = readSmall(base, limit: 1048576);
  final config = jsonDecode(text);
  if (config is! Map) block('Expected Appwrite configuration object');
  final includes = config['includes'];
  if (includes != null && includes is! Map) block('Invalid Appwrite includes');
  Object? rows = config.containsKey('functions')
      ? config['functions']
      : const [];
  if (includes is Map && includes.containsKey('functions')) {
    if (config.containsKey('functions'))
      block('Ambiguous function definitions');
    final path = appwriteJsonPath(includes['functions']);
    if (path.endsWith('appwrite.config.json') || local(dir, path) == base)
      block('Invalid functions include');
    rows = jsonDecode(readSmall(local(dir, path), limit: 1048576));
  }
  if (rows is! List || rows.length > 512)
    block('Expected at most 512 function definitions');
  final functions = <String, Map<String, Object>>{};
  for (final row in rows) {
    if (row is! Map) block('Invalid function definition');
    final id = row[r'$id'];
    if (id is! String || !_functionId.hasMatch(id) || functions.containsKey(id))
      block('Missing, invalid or duplicate function ID');
    final name = row['name'] ?? id;
    final runtime = row['runtime'];
    if (name is! String ||
        name.length > 128 ||
        RegExp(r'[\x00-\x1f]').hasMatch(name) ||
        runtime is! String ||
        !RegExp(r'^[a-zA-Z0-9_.-]{1,64}$').hasMatch(runtime))
      block('Invalid function name or runtime');
    final path = appwriteRelative(row['path'], root: true);
    final source = local(dir, path);
    final entry = row['entrypoint'];
    final file = entry == null || entry == '' ? null : appwriteRelative(entry);
    functions[id] = {
      'id': id,
      'name': name,
      'runtime': runtime,
      'path': path,
      'sourcePresent': Directory(source).existsSync(),
      if (file != null) ...{
        'entrypoint': file,
        'entrypointPresent': File(local(source, file)).existsSync(),
      },
      'hasBuildCommand':
          row['commands'] is String &&
          (row['commands'] as String).trim().isNotEmpty,
    };
  }
  return (text: text, config: config, functions: functions);
}

Future<void> _plan(
  String base,
  FunctionInventory inventory,
  List<String> requested,
  String? origin,
  Map<String, Object> report,
) async {
  final dir = File(base).parent.path;
  final (:config, :functions, text: _) = inventory;
  final plan = <Map<String, Object>>[];
  for (final id in requested) {
    final fn = functions[id];
    final blockers = <String>[
      if (fn == null)
        'Unknown function ID'
      else if (fn['sourcePresent'] != true)
        'Missing source directory'
      else if (fn['entrypointPresent'] == false)
        'Missing declared entrypoint',
    ];
    plan.add({'id': id, ...?fn, 'blockers': blockers});
    if (blockers.isNotEmpty) exitCode = 2;
  }
  report['plan'] = plan;
  report['effects'] =
      'Offline source checks only. No builds, starts or invocations.';
  if (origin == null || exitCode != 0) return;
  report['scope'] = 'loopback-function-plan';
  report['effects'] =
      'Read appwlocal state only. No builds, starts or invocations.';
  if (base.endsWith('/appwrite.json') &&
      FileSystemEntity.typeSync(
            '$dir/appwrite.config.json',
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound) {
    block('appwlocal prefers appwrite.config.json in this directory');
  }
  final dashboard = DashboardApi(origin, const Duration(seconds: 5));
  try {
    final detail = await dashboard.workspaceState(dir);
    final remote = detail['functions'];
    if (detail['projectId'] != config['projectId'] ||
        remote is! List ||
        remote.any((f) => f is! Map || f['id'] is! String)) {
      block('Dashboard project or function inventory mismatch');
    }
    report['workspace'] = dashboard.workspace;
    for (final item in plan) {
      final matches = remote.where((f) => f['id'] == item['id']).toList();
      final blockers = item['blockers'] as List<String>;
      if (matches.length != 1) {
        blockers.add('Missing or ambiguous dashboard function');
      } else {
        final fn = matches.single as Map;
        if (fn['runtime'] != item['runtime'] ||
            appwriteRelative(fn['path'], root: true) != item['path'] ||
            (fn['entrypoint'] != null &&
                fn['entrypoint'] != '' &&
                appwriteRelative(fn['entrypoint']) != item['entrypoint'])) {
          blockers.add('Dashboard function definition mismatch');
        }
      }
      item['dashboardMatched'] = blockers.isEmpty;
      if (blockers.isNotEmpty) exitCode = 2;
    }
  } on TimeoutException {
    throw RunnerFault('Dashboard state timeout');
  } on IOException {
    throw RunnerFault('Dashboard state unavailable');
  } finally {
    dashboard.client.close(force: true);
  }
}
