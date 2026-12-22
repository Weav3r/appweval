import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/fixtures.dart';
import 'package:appweval/src/target_policy.dart';

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
}

void checkInventory() {
  Map page(int total, List<String> ids) => {
    'total': total,
    'rows': [
      for (final id in ids) {r'$id': id},
    ],
  };

  final cursors = <String?>[];
  List<Map> scan(List<Map> pages) {
    cursors.clear();
    return fixtureInventory(
      key: 'rows',
      pageSize: 2,
      maximum: 4,
      fetch: (after) {
        cursors.add(after);
        return pages[cursors.length - 1];
      },
    );
  }

  final valid = scan([
    page(3, ['a']),
    page(3, ['b', 'c']),
    page(3, []),
  ]);
  check(valid.length == 3 && cursors.join(',') == 'null,a,c', 'Cursor chain');
  check(scan([page(0, [])]).isEmpty, 'Empty inventory');
  for (final malformed in <List<Map>>[
    [{}],
    [
      {'total': '0', 'rows': []},
    ],
    [
      {
        'total': 1,
        'rows': [null],
      },
    ],
    [page(-1, [])],
    [
      page(5, ['a']),
    ],
    [
      page(3, ['a', 'b', 'c']),
    ],
    [
      page(1, ['../a']),
    ],
    [
      page(2, ['b', 'a']),
    ],
    [
      page(2, ['a']),
      page(2, ['a']),
    ],
    [
      page(2, ['a']),
      page(2, []),
    ],
    [
      page(2, ['a']),
      page(1, []),
    ],
    [
      page(1, ['a']),
      page(1, ['b']),
    ],
  ]) {
    try {
      scan(malformed);
      throw StateError('Malformed inventory accepted');
    } on FormatException {
      // Reject the bad page without following another cursor.
      check(cursors.length == malformed.length, 'Unexpected page count');
    }
  }
}

Future<void> main(List<String> args) async {
  // Interrupt a real process after a committed allocation or retirement, not
  // before entering the adapter. There is no fault injection flag on the CLI.
  if (args.first == 'interrupt') {
    var commits = 0;
    fixtureCommand(
      args.skip(1).toList(),
      {},
      afterCommit: () {
        if (++commits == 3) exit(77);
      },
    );
    throw StateError('Expected interruption');
  }
  checkInventory();
  final cli = File(args.single).absolute.path;
  final home = Directory.systemTemp.createTempSync('appweval-fixture-');
  final env = {'HOME': home.path, 'DART_SUPPRESS_ANALYTICS': 'true'};
  final base = '${home.path}/.local/state/appweval/fixtures';
  Future<Map> run(String command, [int code = 0]) async {
    final result = await Process.run(
      cli,
      command.split(' '),
      environment: env,
      includeParentEnvironment: false,
    );
    check(
      result.exitCode == code,
      '$command: ${result.stdout} ${result.stderr}',
    );
    final report = jsonDecode(result.stdout) as Map;
    check(
      report['liveAllowed'] == false && !result.stdout.contains(home.path),
      'Unsafe output',
    );
    if (code == 3)
      check(report['cleanup'] == 'unresolved', 'Cleanup failure not reported');
    return report;
  }

  Future<void> interrupt(String command) async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      [Platform.script.toFilePath(), 'interrupt', ...command.split(' ')],
      environment: env,
      includeParentEnvironment: false,
    );
    check(result.exitCode == 77, 'Interruption failed: ${result.stderr}');
  }

  Future<void> preflight(int expected, [String? config]) async {
    final result = await Process.run(
      cli,
      [
        'fixture',
        'preflight',
        '--todo',
        if (config != null) ...['--appwrite-config', config],
        '--json',
      ],
      workingDirectory: home.path,
      environment: {...env, 'APPWRITE_PROJECT_ID': 'sample-other'},
      includeParentEnvironment: false,
    );
    check(
      result.exitCode == expected,
      'Policy preflight: ${result.stderr} ${result.stdout}',
    );
    final report = jsonDecode(result.stdout) as Map;
    check(
      report['scope'] == 'todo-policy-only' &&
          report['liveAllowed'] == false &&
          report['runtimeProof'] == 'not verified' &&
          !result.stdout.contains('sample-'),
      'Unsafe preflight output',
    );
  }

  File journal(String id) => File('$base/$id.json');
  try {
    await run('fixture preflight', 2);
    const operator = '--actor test-user --config examples/task-board.yaml';
    await run('todo login', 2);
    await run('login', 2);
    await run('logout', 2);
    await run('login --endpoint other', 2);
    await run('operator cycle $operator', 2);
    await run('operator cycle $operator --approve delete', 2);
    await run('operator preflight $operator --approve create-and-delete', 2);
    await run('operator cleanup $operator --run bad --approve delete', 2);
    await run(
      'operator cycle $operator --approve create-and-delete --actor other',
      2,
    );
    await run('operator preflight $operator --project-id other', 2);
    final policy = File('${home.path}/.local/state/appweval/targets.yaml');
    final missing = await run('operator pending $operator', 2);
    check(
      missing['reason'] == 'Missing private operator targets.yaml',
      'No compiled access fallback',
    );
    policy.parent.createSync(recursive: true);
    void mode(String path, String bits) {
      check(
        Process.runSync('/usr/bin/chmod', [bits, path]).exitCode == 0,
        'Test permissions',
      );
    }

    mode(policy.parent.path, '700');
    const approved =
        '''
version: 1
targets:
  appweval-todo:
    endpoint: $cliEndpoint
    organization: '6b1d10420007fd2720f0'
    operations: [identity, preflight, fixtures]
  appweval-rfg:
    endpoint: $cliEndpoint
    organization: '6b1d10420007fd2720f0'
    operations: [identity, preflight]
''';
    policy.writeAsStringSync(approved);
    mode(policy.path, '644');
    await run('operator pending $operator', 2);
    mode(policy.path, '600');
    mode(policy.parent.path, '755');
    await run('operator pending $operator', 2);
    mode(policy.parent.path, '700');
    policy.writeAsStringSync(approved.replaceFirst(', fixtures', ''));
    final denied = await run('operator pending $operator', 2);
    check(
      denied['reason'] == 'Operation not permitted by operator policy',
      'Missing permission',
    );
    policy.writeAsStringSync(approved);
    final pending = await run('operator pending $operator');
    check(
      pending['developmentProject'] == 'appweval-todo' &&
          (pending['pending'] as List).isEmpty,
      'Expected local operator inventory',
    );
    const pilot = '--actor test-user --config examples/rfg.yaml';
    const schema = 'operator schema-plan --config examples/rfg.yaml';
    await run(schema, 2);
    const apply = 'operator schema-apply --config examples/rfg.yaml --source .';
    final missingActor = await run('$apply --approve apply-schema', 2);
    check(
      missingActor['reason'] == 'Supply --actor ACCOUNT_ID',
      'apply needs actor',
    );
    final missingApproval = await run('$apply --actor test', 2);
    check(
      missingApproval['reason'] ==
          'Schema apply requires --approve apply-schema',
      'apply needs approval',
    );
    await run('$schema --source . --approve create-and-delete', 2);
    await run('$schema --source . --apply', 2);
    final wrongTarget = await run(
      'operator schema-plan $operator --source .',
      2,
    );
    check(
      wrongTarget['reason'] == 'No reviewed schema for this project',
      'Reject unrelated target before session access',
    );
    final catalog =
        File(
            '${home.path}/api_config/dev_app_schema/legacy_app_tables.structural.json',
          )
          ..createSync(recursive: true)
          ..writeAsStringSync('{}');
    final changed = await run('$schema --source ${home.path}', 2);
    check(
      changed['profile'] == 'offline' &&
          changed['reason'] == 'Schema catalog changed; review required' &&
          !changed.containsKey('schema'),
      'Refuse unreviewed structural input',
    );
    check(catalog.readAsStringSync() == '{}', 'Catalog must stay read-only');
    for (final action in [
      'cycle --approve create-and-delete',
      'pending',
      'cleanup --run fx-00000000000000000000000000000000 --approve delete',
    ]) {
      final refused = await run('operator $action $pilot', 2);
      check(
        refused['reason'] == 'No approved fixture adapter for this project',
        'Pilot adapter must be blocked before login',
      );
    }
    final school = await run(
      'operator preflight --actor test-user --config examples/school-report.yaml',
      2,
    );
    check(
      school['reason'] == 'No Appwrite development configuration',
      'Unapproved school project',
    );
    await run('doctor --authenticated --config examples/rfg.yaml', 2);
    await run('doctor $pilot', 2);
    await run('doctor $pilot --authenticated --profile offline', 2);
    await run('doctor --actor test-user --authenticated', 2);
    final proposed = File('${home.path}/checkout/proposed.yaml')
      ..createSync(recursive: true);
    final template = File('examples/rfg.yaml').readAsStringSync();
    proposed.writeAsStringSync(
      template.replaceFirst('appweval-rfg', 'unknown-project'),
    );
    final unapproved = await run(
      'operator preflight --actor test-user --config ${proposed.path}',
      2,
    );
    check(
      unapproved['reason'] == 'Development project not allowlisted',
      'YAML cannot add a project',
    );
    final config = File('${proposed.parent.path}/rfg.appweval.config.json');
    final example = File('examples/targets.example.yaml').readAsStringSync();
    final candidate = File('${proposed.parent.path}/targets.yaml')
      ..writeAsStringSync(example);
    proposed.writeAsStringSync(
      template.replaceFirst('appweval-rfg', 'inventory-demo'),
    );
    config.writeAsStringSync(
      jsonEncode({
        'projectId': 'inventory-demo',
        'endpoint': 'https://sandbox.example.invalid/v1',
      }),
    );
    final inspect = 'operator check --config ${proposed.path}';
    await run(inspect, 2); // A checkout cannot add a project.
    policy.deleteSync();
    Link(policy.path).createSync(candidate.path);
    await run(inspect, 2);
    Link(policy.path).deleteSync();
    policy.writeAsStringSync(example);
    mode(policy.path, '600');
    final verified = await run(inspect);
    check(
      verified['profile'] == 'offline' &&
          verified['identity'] == 'not checked' &&
          verified['developmentProject'] == 'inventory-demo',
      'Runtime enrollment without rebuilding',
    );
    await run('$inspect --actor other', 2);
    await run(
      'operator cycle --actor test-user --config ${proposed.path} --approve create-and-delete',
      2,
    );
    policy.writeAsStringSync(
      example.replaceFirst(
        'identity, preflight',
        'identity, preflight, fixtures',
      ),
    );
    await run(inspect, 2);
    policy.writeAsStringSync(approved);
    await run(
      inspect,
      2,
    ); // Removing the grant takes effect on the same executable.
    proposed.writeAsStringSync(template);
    config.writeAsStringSync(
      jsonEncode({'projectId': 'appweval-todo', 'endpoint': cliEndpoint}),
    );
    final mismatch = await run(
      'operator preflight --actor test-user --config ${proposed.path}',
      2,
    );
    check(
      mismatch['reason'] ==
          'Appwrite project or endpoint does not match the allowlist',
      'Reject crossed development links before access',
    );
    final link = File('${home.path}/examples/task_board/appwrite.config.json');
    await preflight(2);
    link.parent.createSync(recursive: true);
    const valid = {
      'projectId': 'appweval-todo',
      'endpoint': 'https://appw.appexpanse.space/v1',
    };
    for (final invalid in [
      '{sample-secret',
      '{}',
      '${jsonEncode(valid)}${' ' * 1048576}',
      jsonEncode({...valid, 'environmentId': 'production'}),
      jsonEncode({...valid, 'projectId': 'sample-production'}),
      jsonEncode({...valid, 'endpoint': 'https://sample-other.invalid/v1'}),
    ]) {
      link.writeAsStringSync(invalid);
      await preflight(2);
    }
    link.writeAsStringSync(jsonEncode(valid));
    await preflight(0);
    const basePath = 'appwrite/dev.config.json';
    final dev = File('${home.path}/$basePath')..createSync(recursive: true);
    final shared = File('${dev.parent.path}/resources.json')
      ..writeAsStringSync('[]');
    final split = {
      ...valid,
      'includes': {'functions': './resources.json'},
    };
    dev.writeAsStringSync(jsonEncode(split));
    await preflight(0, basePath);
    final selection = ProjectLink.validate(
      home.path,
      basePath,
      'appweval-todo',
      valid['endpoint']!,
    );
    check(
      selection.arguments(['project', 'get']).join(' ') ==
          'project get --config-file ${dev.path}',
      'Explicit absolute CLI config',
    );
    shared.writeAsStringSync('[{}]');
    try {
      selection.arguments(['project', 'get']);
      throw StateError('Changed include accepted');
    } on FormatException {
      /* expected */
    }
    shared.writeAsStringSync('{}');
    await preflight(2, basePath);
    shared.writeAsStringSync('[]');
    for (final bad in [
      {...split, 'projectId': 'sample-prod'},
      {...split, 'functions': []},
      {
        ...valid,
        'includes': {'unsupported': 'resources.json'},
      },
      for (final ref in [
        '../resources.json',
        '/resources.json',
        'https://other.invalid/file.json',
        'missing.json',
        'appwrite.json',
        'resources.json#frag',
      ])
        {
          ...valid,
          'includes': {'functions': ref},
        },
    ]) {
      dev.writeAsStringSync(jsonEncode(bad));
      await preflight(2, basePath);
    }
    dev.writeAsStringSync(jsonEncode(split));
    final target = shared.renameSync('${shared.path}.original');
    Link(shared.path).createSync(target.path);
    await preflight(2, basePath);
    await preflight(2, '../dev.json');
    await run('fixture cycle --appwrite-config dev.json', 2);
    final other = link.renameSync('${link.path}.other');
    Link(link.path).createSync(other.path);
    await preflight(2);
    await run('fixture prepare --todo', 2);
    await run('fixture preflight --todo --host', 2); // retired package flag
    await run('fixture preflight --project untrusted', 2);
    await run('fixture preflight --run fx-00000000000000000000000000000000', 2);
    final plan = await run('fixture plan');
    check(
      !Directory(base).existsSync() && plan['borrowed'].single == 'policy',
      'Plan mutated state',
    );
    await run('fixture prepare --profile live', 2);
    await run('fixture cycle --todo', 2);
    await run('fixture cycle --apply', 2);
    final cycle = await run('fixture cycle');
    check(
      cycle['verification'] == 'passed' &&
          cycle['cleanup'] == 'verified' &&
          cycle['cleanupPreview'].join(',') ==
              'receipt,task,membership,actor,marker' &&
          cycle['cleanupOrder'].isEmpty &&
          cycle['remaining'] == 0 &&
          cycle['phase'] == 'clean',
      'Synthetic cycle',
    );
    await run('fixture cycle --run ${cycle['fixture']}', 2);
    await run('fixture verify-clean --run ${cycle['fixture']}');
    await run('cleanup --run ../other --apply', 2);
    await run(
      'cleanup --run fx-00000000000000000000000000000000 --apply --dry-run',
      2,
    );
    await interrupt('fixture prepare');
    final id = (await run('fixture pending'))['pending'].single as String;
    check(
      (await run('fixture describe --run $id'))['remaining'] == 2,
      'Partial seed',
    );
    await run('fixture verify --run $id', 2);
    await run('fixture prepare --run $id');
    final file = journal(id);
    final original = file.readAsStringSync();
    await run('fixture prepare --run $id');
    await run('fixture verify --run $id');
    final dry = await run('cleanup --run $id --dry-run');
    check(
      dry['cleanupOrder'].join(',') == 'receipt,task,membership,actor,marker',
      'Deletion order',
    );
    check(
      file.readAsStringSync() == original,
      'Duplicate preparation or dry run wrote rows',
    );
    await run('fixture verify-clean --run $id', 3);
    await run('cleanup --run $id', 2);
    final others = await Future.wait([
      run('fixture prepare'),
      run('fixture prepare'),
    ]);
    final ids = others.map((r) => r['fixture'] as String).toSet();
    check(ids.length == 2 && !ids.contains(id), 'Run collision');
    final snapshots = {
      for (final other in ids) other: journal(other).readAsStringSync(),
    };
    final lock = File('$base/$id.lock').openSync(mode: FileMode.append)
      ..lockSync();
    try {
      await run('cleanup --run $id --apply', 3);
    } finally {
      lock.closeSync();
    }
    check(file.readAsStringSync() == original, 'Busy run was changed');
    for (final change in <void Function(Map)>[
      (s) => s['rows'][1]['role'] = 'admin',
      (s) => s['rows'][2]['active'] = false,
      (s) => s['rows'][2]['access'] = 'all',
      (s) => s['rows'][4]['count'] = 2,
      (s) => s['rows'].removeLast(),
      (s) => s['jobs'] = 1,
      (s) => s['rows'][0]['owner'] = ids.first,
      (s) => s['rows'][0]['tenant'] = 'tenant-${ids.first}',
      (s) => s['rows'][0]['ownership'] = 'borrowed',
      (s) => s['rows'][0]['kind'] = 'schema',
    ]) {
      final state = jsonDecode(original) as Map;
      change(state);
      final changed = jsonEncode(state);
      file.writeAsStringSync(changed);
      await run('fixture verify --run $id', 2);
      await run('fixture prepare --run $id', 2);
      await run('cleanup --run $id --dry-run', 2);
      await run('cleanup --run $id --apply', 3);
      check(file.readAsStringSync() == changed, 'Unverified rows changed');
      check(
        (await run('fixture pending'))['pending'].contains(id),
        'Unresolved fixture hidden',
      );
    }
    file.writeAsStringSync(original);
    final staging = '$base/$id.tmp';
    Link(staging).createSync(journal(ids.first).path);
    await run('cleanup --run $id --apply', 3);
    Link(staging).deleteSync();
    Directory(staging).createSync();
    final failed = await run('cleanup --run $id --apply', 3);
    check(
      !failed.containsKey('remaining') && file.readAsStringSync() == original,
      'Uncommitted cleanup was reported',
    );
    Directory(staging).deleteSync();
    File(staging).writeAsStringSync('{');
    await interrupt('cleanup --run $id --apply');
    final partial = await run('fixture describe --run $id');
    check(
      partial['phase'] == 'cleaning' &&
          partial['cleanupOrder'].join(',') == 'membership,actor,marker',
      'Interrupted deletion order',
    );
    await run('fixture prepare --run $id', 2);
    await run('fixture verify-clean --run $id', 3);
    await run('cleanup --run $id --apply');
    final clean = file.readAsStringSync();
    await run('cleanup --run $id --apply');
    check(file.readAsStringSync() == clean, 'Cleanup retry mutated state');
    await run('fixture verify-clean --run $id');
    await run('fixture prepare --run $id', 2);
    for (final other in ids) {
      check(
        journal(other).readAsStringSync() == snapshots[other],
        'Cross-run contamination',
      );
      await run('fixture verify --run $other');
      await run('cleanup --run $other --apply');
      await run('fixture verify-clean --run $other');
    }
    check((await run('fixture pending'))['pending'].isEmpty, 'Residue');
    print(
      'PASS: synthetic fixture recovery, prerequisites, ownership, concurrency and teardown',
    );
  } finally {
    home.deleteSync(recursive: true);
  }
}
