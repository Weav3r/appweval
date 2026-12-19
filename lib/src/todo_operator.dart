part of 'fixtures.dart';

// Never share a journal between synthetic fixtures or different operators.
String _cliStore(String? actor) => actor == null
    ? _CliFixture.store
    : 'todo-${digest('appweval-todo:$actor')}';

// Explicit operator action only. There is no route here from verify, YAML,
// Flutter, or the ordinary offline fixture commands.
Future<void> todoOperator(List<String> args, Map<String, Object> report) async {
  final login = args.length == 2 && ['login', 'logout'].contains(args[1]);
  if (login &&
      (!stdin.hasTerminal || !stdout.hasTerminal || !stderr.hasTerminal)) {
    block('Run Todo login or logout in a private interactive terminal');
  }
  final options = <String, String>{};
  for (var i = 2; i < args.length; i++) {
    final key = args[i];
    if (!['--actor', '--appwrite-config', '--run', '--approve'].contains(key) ||
        options.containsKey(key) ||
        ++i == args.length ||
        args[i].startsWith('-')) {
      block('Invalid Todo operator arguments');
    }
    options[key] = args[i];
  }
  final actor = options['--actor'];
  final config = options['--appwrite-config'];
  if (!login &&
      (actor == null ||
          !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,35}$').hasMatch(actor) ||
          config == null)) {
    block('Supply --actor ACCOUNT_ID and --appwrite-config RELATIVE_PATH');
  }
  final run = options['--run'];
  final approval = options['--approve'];
  final command = switch ((args.elementAtOrNull(1), run, approval)) {
    ('login' || 'logout', null, null) when login => <String>[],
    ('preflight', null, null) => ['fixture', 'preflight'],
    ('pending', null, null) => ['fixture', 'pending'],
    ('cycle', null, 'create-and-delete') => ['fixture', 'cycle'],
    ('cleanup', final String id, null) => ['cleanup', '--run', id, '--dry-run'],
    ('cleanup', final String id, 'delete') => [
      'cleanup',
      '--run',
      id,
      '--apply',
    ],
    ('verify-clean', final String id, null) => [
      'fixture',
      'verify-clean',
      '--run',
      id,
    ],
    _ => block(
      'Use Todo preflight, pending, cycle --approve create-and-delete, cleanup or verify-clean',
    ),
  };
  if (run != null && !_handle.hasMatch(run)) block('Invalid fixture handle');
  final root = Directory.current.resolveSymbolicLinksSync();
  final link = login
      ? null
      : ProjectLink.validate(root, config!, 'appweval-todo', todoEndpoint);
  report['profile'] = 'supervised-todo';
  report['liveBlocker'] = 'Unattended live operations remain disabled';
  report['operation'] = args[1];
  if (args[1] == 'pending') {
    report['pending'] = _pending(_cliStore(actor!), _CliFixture.read);
    return;
  }
  final home = _store('todo-cli');
  final work = _store('todo-cli-work');
  // Use the installed npm Linux executable directly, without shell, mise,
  // candidate PATH entries, Node hooks or a caller-selected executable.
  final binary = File(
    '${Platform.environment['HOME']}/.local/share/mise/installs/node/26.7.0/lib/node_modules/appwrite-cli/node_modules/appwrite-cli-linux-x64/bin/appwrite',
  );
  if (!binary.existsSync() ||
      binary.resolveSymbolicLinksSync() != binary.path ||
      binary.path.startsWith('$root/') ||
      sha256.convert(binary.readAsBytesSync()).toString() !=
          '4ce3f67de758166b3a06e66b367c7724b4016d68b3995690f5f8c86ee861b664') {
    block('Reviewed Linux Appwrite CLI 28.19.0 unavailable');
  }
  final lock = File(
    local(work, 'operator.lock'),
  ).openSync(mode: FileMode.append);
  try {
    lock.lockSync();
    final environment = {
      'HOME': home,
      'PATH': '/usr/bin',
      'APPWRITE_NO_UPDATE_CHECK': '1',
      'NO_COLOR': '1',
    };
    ({int exit, String output}) invoke(List<String> argv) {
      try {
        final result = Process.runSync(
          '/usr/bin/timeout',
          ['-k', '1', '20', binary.path, ...argv],
          workingDirectory: work,
          includeParentEnvironment: false,
          environment: environment,
          stderrEncoding: null,
        );
        return (exit: result.exitCode, output: result.stdout as String);
      } on ProcessException {
        block('Appwrite CLI unavailable');
      }
    }

    final version = invoke(['--version']);
    if (version.exit != 0 ||
        version.output.trim() != 'appwrite version 28.19.0')
      block('Unexpected Appwrite CLI version');
    if (login) {
      // Give the CLI the terminal directly. Never read its prompts or response.
      final process = await Process.start(
        binary.path,
        args[1] == 'login' ? ['login', '--endpoint', todoEndpoint] : ['logout'],
        mode: ProcessStartMode.inheritStdio,
        workingDirectory: work,
        includeParentEnvironment: false,
        environment: environment,
      );
      if (await process.exitCode != 0)
        block('Isolated Appwrite session operation failed');
      return;
    }
    fixtureCommand(
      command,
      report,
      operatorId: actor!,
      cli: (args) => invoke(link!.arguments(args)),
    );
  } finally {
    lock.closeSync();
  }
}
