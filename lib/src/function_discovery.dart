import 'dart:convert';
import 'dart:io';
import 'changes.dart';
import 'config.dart';

// Inventory only. Never register a workspace or read deployment credentials.
Future<void> discoverFunctions(
  String root,
  String? selected,
  Map<String, Object> report,
) async {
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
  report['scope'] = 'offline-function-inventory';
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
  if (base.endsWith('/api_config/appwrite.json'))
    block('Protected legacy manifest');
  final dir = File(base).parent.path;
  final config = jsonDecode(readSmall(base, limit: 1048576));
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
  final seen = <String>{};
  final functions = <Map<String, Object>>[];
  for (final row in rows) {
    if (row is! Map) block('Invalid function definition');
    final id = row[r'$id'];
    if (id is! String ||
        !RegExp(r'^[A-Za-z0-9_][A-Za-z0-9._-]{0,35}$').hasMatch(id) ||
        !seen.add(id))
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
    functions.add({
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
    });
  }
  report['manifest'] = manifest;
  report['functions'] = functions;
}
