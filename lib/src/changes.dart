import 'dart:io';
import 'config.dart';

Future<String> gitCommand(
  String path,
  List<String> args, {
  bool allowMissing = false,
}) async {
  final result = await Process.run(
    '/usr/bin/git',
    [
      '-c',
      'core.fsmonitor=false',
      '-c',
      'core.hooksPath=/dev/null',
      '--no-lazy-fetch',
      '--no-replace-objects',
      ...args,
    ],
    workingDirectory: path,
    includeParentEnvironment: false,
    environment: const {
      'PATH': '/usr/bin:/bin',
      'GIT_CONFIG_NOSYSTEM': '1',
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_OPTIONAL_LOCKS': '0',
      'GIT_ALLOW_PROTOCOL': '',
    },
    stderrEncoding: null,
  );
  if (allowMissing && result.exitCode == 1) return '';
  if (result.exitCode != 0) block('Could not verify Git revision or changes');
  return (result.stdout as String).replaceFirst(RegExp(r'\n$'), '');
}

Future<Set<String>> changedFiles(String root, String base) async {
  if (!RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_./~^-]*$').hasMatch(base))
    block('Invalid base ref');
  // Git can execute configured clean filters even for a name-only diff.
  if ((await gitCommand(root, [
    'config',
    '--name-only',
    '--get-regexp',
    r'^filter\.',
  ], allowMissing: true)).isNotEmpty)
    block('Change discovery refuses repository filters');
  final ancestor = await gitCommand(root, ['merge-base', 'HEAD', base]);
  final paths = <String>{};
  for (final args in [
    [
      'diff',
      '--no-ext-diff',
      '--no-textconv',
      '--name-only',
      '--no-renames',
      '-z',
      ancestor,
      'HEAD',
      '--',
    ],
    [
      'diff',
      '--no-ext-diff',
      '--no-textconv',
      '--name-only',
      '--no-renames',
      '-z',
      '--cached',
      'HEAD',
      '--',
    ],
    [
      'diff',
      '--no-ext-diff',
      '--no-textconv',
      '--name-only',
      '--no-renames',
      '-z',
      '--',
    ],
    ['ls-files', '--others', '--exclude-standard', '-z'],
  ]) {
    paths.addAll(
      (await gitCommand(root, args)).split('\x00').where((p) => p.isNotEmpty),
    );
  }
  return paths;
}

Set<String> affected(Map<String, Map> suites, Set<String> changed) {
  final all = suites.keys.toSet();
  if (changed.isEmpty ||
      suites.values.any(
        (s) => s['linked'] == true || paths(s['changes'] ?? const []).isEmpty,
      ))
    return all;
  final result = <String>{};
  for (final path in changed) {
    final matches = all
        .where(
          (key) => paths(
            suites[key]!['changes'],
          ).any((prefix) => path == prefix || path.startsWith('$prefix/')),
        )
        .toList();
    if (matches.isEmpty) return all;
    result.addAll(matches);
  }
  return result;
}
