import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final report = <String, Object>{
    'version': 1,
    'profile': 'offline',
    'liveAllowed': false,
  };
  try {
    final options = parse(args);
    final path = Directory(
      options['--worktree'] ?? '.',
    ).resolveSymbolicLinksSync();
    report['path'] = path;
    if (!Directory(path).existsSync())
      throw FormatException('Expected a directory');
    final root = Directory(
      await git(path, ['--show-toplevel']),
    ).resolveSymbolicLinksSync();
    if (path != root && !path.startsWith('$root/')) {
      throw FormatException('Git root does not contain the selected path');
    }
    report['root'] = root;
    report['revision'] = await git(path, ['--verify', 'HEAD^{commit}']);
    report['outcome'] = 'passed';
    report['scope'] = 'git-identity';
  } on FormatException catch (error) {
    report['reason'] = error.message;
    exitCode = 2;
  } on ProcessException {
    report['reason'] = 'Git unavailable';
    exitCode = 3;
  } on FileSystemException {
    report['reason'] = 'Cannot resolve worktree';
    exitCode = 2;
  }
  if (exitCode != 0) report['outcome'] = exitCode == 2 ? 'blocked' : 'error';
  stdout.writeln(jsonEncode(report));
}

Map<String, String> parse(List<String> args) {
  const usage =
      'Expected doctor [--worktree PATH] [--profile offline] [--json]';
  if (args.isEmpty || args.first != 'doctor') throw FormatException(usage);
  final options = <String, String>{};
  for (var i = 1; i < args.length; i++) {
    final key = args[i];
    if (options.containsKey(key)) throw FormatException(usage);
    if (key == '--json') {
      options[key] = 'true';
    } else if ((key == '--worktree' || key == '--profile') &&
        ++i < args.length &&
        args[i].isNotEmpty &&
        !args[i].startsWith('--')) {
      options[key] = args[i];
    } else {
      throw FormatException(usage);
    }
  }
  if ((options['--profile'] ?? 'offline') != 'offline') {
    throw FormatException('Only offline discovery is available');
  }
  return options;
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
      'rev-parse',
      ...args,
    ],
    workingDirectory: path,
    includeParentEnvironment: false,
    environment: {
      'PATH': '/usr/bin:/bin',
      'GIT_CONFIG_NOSYSTEM': '1',
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_OPTIONAL_LOCKS': '0',
      'GIT_ALLOW_PROTOCOL': '',
    },
    stderrEncoding: null,
  );
  if (result.exitCode != 0) {
    throw FormatException('No valid Git checkout and commit at selected path');
  }
  return (result.stdout as String).replaceFirst(RegExp(r'\n$'), '');
}
