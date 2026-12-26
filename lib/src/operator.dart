part of 'fixtures.dart';

Map _inspectCli(FixtureCli cli, List<String> args) {
  final result = cli([...args, '--raw']);
  if (result.exit != 0 || result.output.length > 65536) {
    block('CLI identity unavailable; check appweval login');
  }
  final value = jsonDecode(result.output);
  if (value is! Map) block('Malformed CLI identity');
  return value;
}

void checkCliIdentity(
  FixtureCli cli, {
  required String endpoint,
  required String actor,
  required String project,
  required String organization,
}) {
  if (_inspectCli(cli, ['whoami'])['Endpoint'] != endpoint)
    block('Unexpected CLI endpoint');
  final account = _inspectCli(cli, ['account', 'get']);
  if (account[r'$id'] != actor || account['status'] != true)
    block('Unexpected CLI actor or account status');
  final selected = _inspectCli(cli, ['project', 'get']);
  if (selected[r'$id'] != project || selected['teamId'] != organization)
    block('Unexpected CLI project or organization');
}

// Only fixed read operations. Never treat a project link as a resource policy.
void checkCliResources(FixtureCli cli, ReviewedTarget target) {
  bool exact(Object? actual, Set<String> expected) =>
      actual is List &&
      actual.length == expected.length &&
      actual.toSet().containsAll(expected);
  for (final entry in target.functions.entries) {
    final spec = entry.value;
    final worker = _inspectCli(cli, [
      'functions',
      'get',
      '--function-id',
      entry.key,
    ]);
    if (worker[r'$id'] != entry.key ||
        worker['enabled'] != true ||
        worker['runtime'] != spec.runtime ||
        worker['deploymentId'] != spec.deployment ||
        !exact(worker['execute'], spec.execute) ||
        !exact(worker['events'], spec.events) ||
        !exact(worker['scopes'], spec.scopes)) {
      block('Unexpected function configuration');
    }
  }
  final spec = target.database;
  if (spec == null) return;
  final database = _inspectCli(cli, [
    'tablesdb',
    'get',
    '--database-id',
    spec.id,
  ]);
  if (database[r'$id'] != spec.id || database['enabled'] != true) {
    block('Unexpected CLI database');
  }
  for (final table in spec.tableGrants.entries) {
    final meta = _inspectCli(cli, [
      'tablesdb',
      'get-table',
      '--database-id',
      spec.id,
      '--table-id',
      table.key,
    ]);
    if (meta[r'$id'] != table.key ||
        meta['databaseId'] != spec.id ||
        meta['enabled'] != true ||
        meta['rowSecurity'] != true ||
        !exact(meta[r'$permissions'], table.value)) {
      block('Unexpected CLI table or access policy');
    }
  }
}

// Locate the native executable without running a shim, launcher or Node hook.
String _binary(String root) {
  final installs = Directory(
    '${Platform.environment['HOME']}/.local/share/mise/installs/node',
  );
  final candidates = {
    '/usr/bin/appwrite',
    '/usr/local/bin/appwrite',
    if (installs.existsSync())
      for (final dir
          in installs.listSync(followLinks: false).whereType<Directory>())
        '${dir.path}/bin/appwrite',
  };
  for (final path in candidates) {
    final launcher = File(path);
    if (!launcher.existsSync()) continue;
    final resolved = launcher.resolveSymbolicLinksSync();
    final binary = resolved.endsWith('/appwrite-cli/run.js')
        ? File(
            '${File(resolved).parent.path}/node_modules/appwrite-cli-linux-x64/bin/appwrite',
          )
        : File(resolved);
    if (!binary.existsSync() ||
        binary.resolveSymbolicLinksSync() != binary.path ||
        binary.path.startsWith('$root/') ||
        binary.lengthSync() > 67108864)
      continue;
    if (sha256.convert(binary.readAsBytesSync()).toString() ==
        '4ce3f67de758166b3a06e66b367c7724b4016d68b3995690f5f8c86ee861b664')
      return binary.path;
  }
  block('Reviewed Linux Appwrite CLI 28.19.0 unavailable');
}

Future<void> _session({
  required String endpoint,
  String? action,
  void Function(FixtureCli)? use,
  required String root,
}) async {
  // One active account for the reviewed endpoint. Serialize login, logout and
  // complete operations across projects, not just individual CLI invocations.
  final key = 'cli-${digest(endpoint)}';
  final trees = [root, Directory.current.resolveSymbolicLinksSync()];
  final home = privateState(key, trees);
  final work = privateState('$key-work', trees);
  final binary = _binary(root);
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
      final result = Process.runSync(
        '/usr/bin/timeout',
        ['-k', '1', '20', binary, ...argv],
        workingDirectory: work,
        includeParentEnvironment: false,
        environment: environment,
        stderrEncoding: null,
      );
      return (exit: result.exitCode, output: result.stdout as String);
    }

    final version = invoke(['--version']);
    if (version.exit != 0 ||
        version.output.trim() != 'appwrite version 28.19.0')
      block('Unexpected Appwrite CLI version');
    if (action == null) {
      use!(invoke);
      return;
    }
    final process = await Process.start(
      binary,
      action == 'login' ? ['login', '--endpoint', endpoint] : ['logout'],
      mode: ProcessStartMode.inheritStdio,
      workingDirectory: work,
      includeParentEnvironment: false,
      environment: environment,
    );
    if (await process.exitCode != 0)
      block('Isolated Appwrite session operation failed');
  } finally {
    lock.closeSync();
  }
}

Future<void> operatorCommand(
  List<String> args,
  Map<String, Object> report,
) async {
  report['profile'] = 'supervised';
  report['liveBlocker'] = 'Unattended live operations remain disabled';
  final root = Directory.current.resolveSymbolicLinksSync();
  if (args.first == 'login' || args.first == 'logout') {
    if (!(args.length == 1 || args.length == 3 && args[1] == '--project') ||
        !stdin.hasTerminal ||
        !stdout.hasTerminal ||
        !stderr.hasTerminal)
      block('Run login or logout in a private interactive terminal');
    final grants = operatorPolicy([root]);
    final endpoints = grants.values.map((g) => g.endpoint).toSet();
    final endpoint = args.length == 3
        ? grants[args.last]?.endpoint
        : endpoints.length == 1
        ? endpoints.single
        : null;
    if (endpoint == null) block('Select an approved --project ID');
    report['operation'] = args.first;
    return _session(action: args.first, root: root, endpoint: endpoint);
  }
  final planning = args.elementAtOrNull(1) == 'schema-plan';
  final applying = args.elementAtOrNull(1) == 'schema-apply';
  final schemaOperation = planning || applying;
  final verifyReceipt = args.elementAtOrNull(1) == 'verify-fixture';
  final allowed = {
    '--actor',
    '--config',
    if (schemaOperation)
      '--source'
    else if (verifyReceipt) ...[
      '--receipt',
      '--expect',
    ] else ...[
      '--run',
      '--approve',
    ],
    if (applying) '--approve',
  };
  final options = <String, String>{};
  for (var i = 2; i < args.length; i++) {
    final key = args[i];
    if (!allowed.contains(key) ||
        options.containsKey(key) ||
        ++i == args.length ||
        args[i].startsWith('-'))
      block('Invalid operator arguments');
    options[key] = args[i];
  }
  final source = options['--config'];
  if (source == null ||
      !source.endsWith('.yaml') ||
      FileSystemEntity.isLinkSync(source))
    block('Select a reviewed --config YAML file');
  final canonical = File(source).resolveSymbolicLinksSync();
  DevelopmentLink? selection;
  loadConfig(canonical, onDevelopment: (value) => selection = value);
  if (verifyReceipt) {
    final receipt = options['--receipt'];
    final expect = options['--expect'];
    if (receipt == null || !const {'present', 'absent'}.contains(expect)) {
      block('Supply --receipt FILE --expect present|absent');
    }
    return supervisedProject(
      canonical,
      selection,
      options['--actor'],
      report,
      root: root,
      operation: 'verify-fixture',
      receiptPath: receipt,
      expectAbsent: expect == 'absent',
    );
  }
  if (args[1] == 'check') {
    if (options.length != 1) block('Expected operator check --config FILE');
    return supervisedProject(
      canonical,
      selection,
      null,
      report,
      root: root,
      operation: 'check',
    );
  }
  if (planning || applying) {
    final sourceRoot = options['--source'] ?? block('Supply --source CHECKOUT');
    if (applying && options['--actor'] == null)
      block('Supply --actor ACCOUNT_ID');
    final continuing =
        applying && options['--approve'] == 'continue-after-numericId';
    if (applying && !continuing && options['--approve'] != 'apply-schema')
      block('Schema apply requires --approve apply-schema');
    if (planning && options.containsKey('--approve'))
      block('schema-plan does not accept approval');
    return supervisedProject(
      canonical,
      selection,
      options['--actor'],
      report,
      root: root,
      operation: applying ? 'schema-apply' : 'schema-plan',
      schemaSource: sourceRoot,
      applySchema: applying,
      continueAfterNumericId: continuing,
    );
  }
  final run = options['--run'];
  final command = switch ((
    args.elementAtOrNull(1),
    run,
    options['--approve'],
  )) {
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
      'Expected preflight, pending, cycle --approve create-and-delete, cleanup or verify-clean',
    ),
  };
  if (run != null && !_handle.hasMatch(run)) block('Invalid fixture handle');
  return supervisedProject(
    canonical,
    selection,
    options['--actor'],
    report,
    root: root,
    command: command,
    operation: args[1],
  );
}

Future<String> _selectOperator(
  String? supplied,
  String? saved,
  String project,
) async {
  if (supplied == '@saved')
    return saved ?? block('No saved operator for this project');
  if (supplied == null && saved != null) {
    if (!stdin.hasTerminal || !stderr.hasTerminal) {
      block('Choose --actor @saved or --actor ACCOUNT_ID');
    }
    stderr.write(
      'Operator for $project: [r]euse saved ID, [n]ew ID for this run, or [c]ancel? ',
    );
    await stderr.flush();
    final answer = stdin.readLineSync()?.trim().toLowerCase();
    if (answer == 'r') return saved;
    if (answer != 'n') block('Operator selection cancelled');
    final echo = stdin.echoMode;
    try {
      stdin.echoMode = false;
      stderr.write('Operator account ID (hidden): ');
      await stderr.flush();
      supplied = stdin.readLineSync()?.trim();
    } finally {
      stdin.echoMode = echo;
      stderr.writeln();
    }
  }
  if (supplied == null ||
      !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,35}$').hasMatch(supplied)) {
    block('Supply --actor ACCOUNT_ID');
  }
  return supplied;
}

Future<void> supervisedProject(
  String canonical,
  DevelopmentLink? selection,
  String? suppliedActor,
  Map<String, Object> report, {
  required String root,
  List<String>? command,
  String operation = 'identity',
  String? receiptPath,
  bool expectAbsent = false,
  String? schemaSource,
  bool applySchema = false,
  bool continueAfterNumericId = false,
}) async {
  final offlinePlan = schemaSource != null && suppliedActor == null;
  if (offlinePlan) report['profile'] = 'offline';
  if (selection == null) block('No Appwrite development configuration');
  final project = selection.project;
  final checking = operation == 'check';
  if (checking) report['profile'] = 'offline';
  final base = File(canonical).parent.path;
  final grant = offlinePlan
      ? null
      : operatorPolicy([root, base])[project] ??
            block('Development project not allowlisted');
  final target = grant?.target ?? reviewedTarget(project);
  final endpoint = grant?.endpoint ?? cliEndpoint;
  final link = ProjectLink.validate(base, selection.config, project, endpoint);
  report.addAll({
    'profile': offlinePlan || checking ? 'offline' : 'supervised',
    'operation': operation,
    'developmentProject': project,
    'liveBlocker': 'Unattended live operations remain disabled',
  });
  if (checking) {
    report['policy'] = 'verified configuration only';
    report['identity'] = 'not checked';
    return;
  }
  final plan = schemaSource == null
      ? null
      : schemaPlan(schemaSource, project, link);
  if (plan != null && suppliedActor == null) {
    report['identity'] = 'not checked';
    report['schema'] = plan;
    return;
  }
  final hasAdapter = _CliFixture.supports(target);
  if (!hasAdapter &&
      plan == null &&
      operation != 'identity' &&
      operation != 'verify-fixture' &&
      operation != 'preflight')
    block('No approved fixture adapter for this project');
  final permission = switch (operation) {
    'identity' || 'schema-plan' => 'identity',
    'preflight' => 'preflight',
    'verify-fixture' => 'fixture-read',
    'schema-apply' => 'schema-apply',
    _ => 'fixtures',
  };
  if (grant == null || !grant.operations.contains(permission)) {
    block('Operation not permitted by operator policy');
  }
  // Write and recovery workflows retain their explicit operator requirement.
  final actor = await _selectOperator(
    suppliedActor,
    const {'identity', 'preflight', 'fixture-read'}.contains(permission)
        ? grant.operatorActor
        : null,
    project,
  );
  final receipt = operation == 'verify-fixture'
      ? _FixtureReceipt.read(
          base,
          receiptPath ?? block('Missing receipt'),
          grant,
          actor,
        )
      : null;
  if (operation == 'pending') {
    report['pending'] = _pending(_cliStore(actor), _CliFixture.read);
    return;
  }
  await _session(
    root: root,
    endpoint: endpoint,
    use: (invoke) {
      ({int exit, String output}) cli(List<String> args) =>
          invoke(link.arguments(args));
      if (command == null ||
          operation == 'preflight' ||
          !hasAdapter ||
          applySchema) {
        checkCliIdentity(
          cli,
          endpoint: endpoint,
          actor: actor,
          project: project,
          organization: target.organization,
        );
        if (operation == 'preflight' || receipt != null) {
          checkCliResources(cli, target);
          report['resources'] =
              target.database == null && target.functions.isEmpty
              ? 'not configured'
              : 'verified configuration';
        }
        report['identity'] = 'verified project access only';
        report['fixtureAccess'] = 'not verified';
        if (receipt != null) {
          report['verification'] = 'failed';
          report['receiptSha256'] = receipt.fingerprint;
          report['expect'] = expectAbsent ? 'absent' : 'present';
          report['rows'] = receipt.verify(cli, absent: expectAbsent);
          report['tables'] = receipt.ids.length;
          report['verification'] = 'passed';
          return;
        }
        if (applySchema) {
          final verifiedPlan = plan!;
          final key =
              'schema-${digest(jsonEncode([project, verifiedPlan['database']]))}';
          final journalDir = privateState(key, [
            root,
            Directory.current.resolveSymbolicLinksSync(),
          ]);
          report['schema'] = applyReviewedSchema(
            database: verifiedPlan['database'] as String,
            catalogSha256: verifiedPlan['catalogSha256'] as String,
            tables: (verifiedPlan['tables'] as List).cast<Map>(),
            arguments: link.arguments,
            cli: invoke,
            journalPath: local(journalDir, 'apply.json'),
            reconciledScalars: continueAfterNumericId ? 63 : null,
          );
          report['identity'] = 'verified exact actor, project and organization';
        } else if (plan != null) {
          report['schema'] = plan;
        }
        return;
      }
      fixtureCommand(command, report, operatorId: actor, cli: cli);
    },
  );
}
