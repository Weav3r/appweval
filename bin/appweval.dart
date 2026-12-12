import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/config.dart';
import 'package:appweval/src/diagnostics.dart';
import 'package:appweval/src/target_policy.dart';

Future<void> main(List<String> args) async {
  final report = <String, Object>{
    'version': 1,
    'profile': 'offline',
    'liveAllowed': false,
    'liveBlocker':
        'No verified live runtime evidence. Live operations are disabled.',
  };
  try {
    final options = parse(args);
    final selected = await checkout(
      options['--worktree'] ?? options['--project'] ?? '.',
    );
    report.addAll(selected);
    if (options.containsKey('--project') && options.containsKey('--worktree')) {
      final project = await checkout(options['--project']!);
      if (project['commonDir'] != selected['commonDir'])
        block('Worktree does not belong to project');
    }
    final root = selected['root']!;
    final config = local(root, '.appweval/config.yaml');
    final exists =
        FileSystemEntity.typeSync(config, followLinks: false) !=
        FileSystemEntityType.notFound;
    if (args.first == 'init') {
      if (exists) block('Configuration already exists');
      report['wouldCreate'] = config;
      report['draft'] = draft(root);
    } else {
      if (exists && options.containsKey('--config'))
        block('Ambiguous configuration sources');
      if (!exists && !options.containsKey('--config'))
        block('Missing .appweval/config.yaml; try init --dry-run');
      final source = options['--config'] ?? config;
      if (!source.endsWith('.yaml') || FileSystemEntity.isLinkSync(source)) {
        block('Select a regular .yaml configuration file');
      }
      final specs = loadConfig(source);
      report['config'] = File(source).resolveSymbolicLinksSync();
      final link = options['--link'];
      if (link != null && !specs.values.any((p) => p['linked'] == true))
        block('Unexpected linked checkout');
      final linked = link == null ? null : await checkout(link);
      if (linked != null) report['linked'] = linked;
      final packages = <String, Object>{};
      final roots = <String>{};
      for (final entry in specs.entries) {
        final spec = entry.value;
        final base = spec['linked'] == true ? (linked?['path']) : root;
        final result = base == null
            ? <String, Object>{
                'outcome': 'blocked',
                'blockers': ['Select linked source with --link'],
              }
            : inspectPackage(base, spec);
        if (base != null && !roots.add(result['root'] as String))
          block('Ambiguous package roots');
        final optional = spec['optional'] == true;
        packages[entry.key] = {'optional': optional, ...result};
        if (!optional && result['outcome'] != 'passed') exitCode = 2;
      }
      report['scope'] = 'offline-prerequisites';
      report['packages'] = packages;
      report['optional'] = optionalChecks(options['--appwlocal']);
      final alias = options['--check-policy'];
      if (alias != null) {
        machinePolicy(alias).checkExpiry(DateTime.now().toUtc());
        report['policy'] = 'valid configuration only';
      }
    }
  } on FormatException catch (error) {
    report['reason'] = error.message;
    exitCode = 2;
  } on ProcessException {
    report['reason'] = 'Required system tool unavailable';
    exitCode = 3;
  } on FileSystemException {
    report['reason'] = 'Cannot resolve or read selected paths';
    exitCode = 2;
  }
  report['outcome'] = switch (exitCode) {
    0 => 'passed',
    2 => 'blocked',
    _ => 'error',
  };
  stdout.writeln(jsonEncode(report));
}

Map<String, String> parse(List<String> args) {
  const usage =
      'Expected doctor or init --dry-run [--project PATH] [--worktree PATH] [--profile offline] [--json]';
  if (args.isEmpty || !['init', 'doctor'].contains(args.first)) block(usage);
  final init = args.first == 'init';
  final options = <String, String>{};
  final values = {
    '--worktree',
    '--profile',
    '--project',
    if (!init) ...['--link', '--config', '--appwlocal', '--check-policy'],
  };
  for (var i = 1; i < args.length; i++) {
    final key = args[i];
    if (options.containsKey(key)) block(usage);
    if (key == '--json' || (init && key == '--dry-run')) {
      options[key] = 'true';
    } else if (values.contains(key) &&
        ++i < args.length &&
        args[i].isNotEmpty &&
        !args[i].startsWith('--')) {
      options[key] = args[i];
    } else {
      block(usage);
    }
  }
  if (init && !options.containsKey('--dry-run')) block(usage);
  if ((options['--profile'] ?? 'offline') != 'offline')
    block('Only offline discovery is available');
  return options;
}

Future<Map<String, String>> checkout(String input) async {
  final path = Directory(input).resolveSymbolicLinksSync();
  if (!Directory(path).existsSync()) block('Expected a directory');
  final root = Directory(
    await git(path, ['--show-toplevel']),
  ).resolveSymbolicLinksSync();
  if (path != root && !path.startsWith('$root/'))
    block('Git root does not contain the selected path');
  return {
    'path': path,
    'root': root,
    'commonDir': Directory(
      await git(path, ['--path-format=absolute', '--git-common-dir']),
    ).resolveSymbolicLinksSync(),
    'revision': await git(path, ['--verify', 'HEAD^{commit}']),
    'branch': await git(path, ['--abbrev-ref', 'HEAD']),
  };
}

Future<String> git(String path, List<String> args) async {
  final result = await Process.run(
    '/usr/bin/git',
    [
      '-c',
      'core.fsmonitor=false',
      '-c',
      'core.hooksPath=/dev/null',
      '--no-lazy-fetch',
      '--no-replace-objects',
      'rev-parse',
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
  if (result.exitCode != 0)
    block('No valid Git checkout and commit at selected path');
  return (result.stdout as String).replaceFirst(RegExp(r'\n$'), '');
}
