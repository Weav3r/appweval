import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/fixtures.dart';

void check(bool ok, String message) {
  if (!ok) throw StateError(message);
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

  // Exercise the fixed machine path inside a disposable user namespace. Never
  // bind the host /etc, share the network or read an actual operator policy.
  Future<void> preflight(String secondProject, int expected) async {
    final policy = File('${home.path}/synthetic.yaml');
    policy.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'targets': {
          for (final alias in ['school-report', 'rfg'])
            alias: {
              'environment': 'dedicated-test',
              'endpoint': 'https://$alias.invalid/v1',
              'project': alias == 'rfg' ? secondProject : 'sample-school',
              'database': 'sample-db',
              'tenant': 'sample-tenant',
              'actor': 'sample-actor',
              'runtimes': {
                'client': 'app',
                'database': 'db',
                'function': 'fn',
                'worker': 'job',
              },
              'operations': ['read', 'fixture.create', 'fixture.delete'],
              'expires': '2099-01-01T00:00:00.000Z',
            },
        },
      }),
    );
    final result = await Process.run('/usr/bin/bwrap', [
      '--unshare-all',
      '--uid',
      '0',
      '--gid',
      '0',
      '--ro-bind',
      '/usr',
      '/usr',
      '--symlink',
      'usr/lib',
      '/lib',
      '--symlink',
      'usr/lib',
      '/lib64',
      '--dev',
      '/dev',
      '--proc',
      '/proc',
      '--dir',
      '/etc/appweval',
      '--ro-bind',
      policy.path,
      '/etc/appweval/targets.yaml',
      '--ro-bind',
      cli,
      '/appweval',
      '--',
      '/appweval',
      'fixture',
      'preflight',
      '--json',
    ], includeParentEnvironment: false);
    check(
      result.exitCode == expected,
      'Policy preflight: ${result.stderr} ${result.stdout}',
    );
    final report = jsonDecode(result.stdout) as Map;
    check(
      report['scope'] == 'pilot-policy-only' &&
          report['liveAllowed'] == false &&
          report['runtimeProof'] == 'not verified' &&
          !result.stdout.contains('sample-'),
      'Unsafe preflight output',
    );
  }

  File journal(String id) => File('$base/$id.json');
  try {
    await preflight('sample-rfg', 0);
    await preflight('sample-school', 2);
    await run('fixture preflight --project untrusted', 2);
    await run('fixture preflight --run fx-00000000000000000000000000000000', 2);
    final plan = await run('fixture plan');
    check(
      !Directory(base).existsSync() && plan['borrowed'].single == 'policy',
      'Plan mutated state',
    );
    await run('fixture prepare --profile live', 2);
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
    ]) {
      final state = jsonDecode(original) as Map;
      change(state);
      file.writeAsStringSync(jsonEncode(state));
      await run('fixture verify --run $id', 2);
      await run('fixture prepare --run $id', 2);
    }
    for (final change in <void Function(Map)>[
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
