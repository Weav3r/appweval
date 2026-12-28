import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/appwlocal.dart';
import 'package:appweval/src/runtime.dart';
import 'package:appweval/src/changes.dart';
import 'package:appweval/src/config.dart';
import 'package:appweval/src/diagnostics.dart';
import 'package:appweval/src/evidence.dart';
import 'package:appweval/src/fixtures.dart';
import 'package:appweval/src/function_discovery.dart';
import 'package:appweval/src/target_policy.dart';
import 'package:appweval/src/verify.dart';
import 'package:appweval/src/journey.dart';

Future<void> main(List<String> args) async {
  final report = <String, Object>{
    'version': 1,
    'profile': 'offline',
    'liveAllowed': false,
    'liveBlocker':
        'No verified live runtime evidence. Live operations are disabled.',
  };
  try {
    if (const {'login', 'logout', 'operator'}.contains(args.firstOrNull)) {
      await operatorCommand(args, report);
    } else if (args.isNotEmpty && ['fixture', 'cleanup'].contains(args.first)) {
      fixtureCommand(args, report);
    } else {
      final options = parse(args);
      if (runtimeActions.contains(args.first)) {
        await runtimeCommand(args.first, options, report);
      } else {
        await dispatch(args.first, options, report);
      }
    }
  } on RunnerFault catch (error) {
    report['reason'] = error.message;
    exitCode = 3;
  } on FormatException catch (e) {
    report['reason'] = e.source == null ? e.message : 'Invalid input';
    exitCode = 2;
  } on ProcessException {
    report['reason'] = 'Required system tool unavailable';
    exitCode = 3;
  } on FileSystemException {
    report['reason'] = 'Cannot resolve or access selected paths';
    exitCode = report.containsKey('evidence') ? 3 : 2;
  }
  report['outcome'] =
      (report['run'] as Map?)?['outcome'] ??
      switch (exitCode) {
        0 => 'passed',
        1 => 'failed',
        2 => 'blocked',
        _ => 'error',
      };
  final summary = args.firstOrNull == 'inspect' && args.contains('--summary');
  stdout.writeln(jsonEncode(summary ? monitorSummary(report) : report));
}

Future<void> dispatch(
  String action,
  Map<String, String> options,
  Map<String, Object> report,
) async {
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
  if (action == 'function' || options.containsKey('--functions')) {
    await discoverFunctions(
      root,
      options['--manifest'],
      report,
      ids: options['--functions'],
      origin: options['--origin'],
    );
    return;
  }
  final config = local(root, '.appweval/config.yaml');
  final exists =
      FileSystemEntity.typeSync(config, followLinks: false) !=
      FileSystemEntityType.notFound;
  if (action == 'init') {
    if (exists) block('Configuration already exists');
    report['wouldCreate'] = config;
    report['draft'] = draft(root);
    return;
  }
  if (exists && options.containsKey('--config'))
    block('Ambiguous configuration sources');
  if (!exists && !options.containsKey('--config'))
    block('Missing .appweval/config.yaml; try init --dry-run');
  final source = options['--config'] ?? config;
  if (!source.endsWith('.yaml') || FileSystemEntity.isLinkSync(source))
    block('Select a regular .yaml configuration file');
  final canonical = File(source).resolveSymbolicLinksSync();
  report['config'] = canonical;
  final link = options['--link'];
  final linked = link == null ? null : await checkout(link);
  if (linked != null) report['linked'] = linked;
  if (action == 'inspect') {
    final store = Evidence(root, canonical, linked?['path'], existing: true);
    final id = options['--run'];
    final run = id == null ? store.last() : store.read(id);
    report['run'] = run;
    report['evidence'] = '${store.path}/${run['id']}';
    exitCode = statusCode(run['outcome']);
    return;
  }
  DevelopmentLink? development;
  final specs = loadConfig(
    canonical,
    execution: action != 'doctor' && options['journey'] != 'list',
    onDevelopment: (value) => development = value,
  );
  if (link != null && !specs.values.any((p) => p['linked'] == true))
    block('Unexpected linked checkout');
  if (action == 'journey' || action == 'run') {
    final found = discoverJourneys(
      specs,
      root,
      linked?['path'],
      options['--package'],
    );
    if (options['journey'] == 'list') {
      report['journeys'] = [
        for (final j in found)
          {
            'package': j.package,
            'scenario': j.name,
            'test': j.spec.test,
            if (j.debugTarget != null) 'debugTarget': j.debugTarget!,
            'timeoutSeconds': j.spec.timeout ?? 120,
            if (j.spec.actors.isNotEmpty) 'declaredActors': j.spec.actors,
            if (j.spec.readinessSuites.isNotEmpty)
              'readinessSuites': j.spec.readinessSuites,
            'prerequisites': j.spec.prerequisites,
            if (j.spec.assertions.isNotEmpty) 'assertions': j.spec.assertions,
            'teardown': j.spec.teardown,
          },
      ];
      if (found.isEmpty) block('No Flutter integration tests found');
      return;
    }
    final matches = found.where((j) => j.name == options['--scenario']);
    if (matches.isEmpty) block('Unknown scenario; use journey list');
    if (matches.length != 1) block('Select one journey with --package');
    final selected = matches.single;
    final client = specs[selected.package]!;
    final readiness = {
      if (action == 'run')
        for (final name in selected.spec.readinessSuites) name: specs[name]!,
    };
    specs
      ..clear()
      ..addAll(readiness);
    specs[selected.package] = {
      ...client,
      'tests': [
        options['journey'] == 'debug'
            ? selected.debugTarget ??
                  block('Missing reviewed _debug.dart companion')
            : selected.spec.test,
      ],
      'selectedJourney': selected.spec,
    };
  }
  final packages = <String, Map>{};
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
    if (action == 'doctor' && !optional && result['outcome'] != 'passed')
      exitCode = 2;
  }
  if (action != 'doctor')
    return verify(action, options, report, specs, packages);
  report['scope'] = 'offline-prerequisites';
  report['packages'] = packages;
  report['optional'] = optionalChecks(options['--appwlocal']);
  if (options.containsKey('--authenticated')) {
    report['scope'] = 'prerequisites-and-project-access';
    await supervisedProject(
      canonical,
      development,
      options['--actor'],
      report,
      root: root,
    );
  }
  final alias = options['--check-policy'];
  if (alias != null) {
    checkProjectLink(root, alias);
    report['policy'] = 'valid configuration only';
  }
}

const runtimeActions = {'up', 'status', 'invoke', 'down'};

Map<String, String> parse(List<String> args) {
  if (args.firstOrNull == 'run') {
    if (args.length < 2 || args[1].startsWith('-')) block('Expected run NAME');
    return parse(['journey', 'run', '--scenario', ...args.skip(1)]);
  }
  const usage =
      'Expected doctor, init --dry-run, function list [--manifest PATH], run NAME, journey list|run|debug, plan [--functions IDS [--manifest PATH] [--origin URL]], verify, inspect --last|--run ID, rerun --failed, up, status, invoke, down, fixture, cleanup, login, logout or operator';
  if (args.isEmpty ||
      ![
        'init',
        'function',
        'journey',
        'doctor',
        'plan',
        'verify',
        'inspect',
        'rerun',
        ...runtimeActions,
      ].contains(args.first))
    block(usage);
  final action = args.first;
  final select = action == 'plan' || action == 'verify';
  final journey = action == 'journey';
  final functions = action == 'function';
  if (functions && args.elementAtOrNull(1) != 'list') block(usage);
  if (journey &&
      !const {'list', 'run', 'debug'}.contains(args.elementAtOrNull(1)))
    block(usage);
  final requiredFlag = const {'init': '--dry-run', 'rerun': '--failed'}[action];
  final flags = {
    '--json',
    if (action == 'doctor') '--authenticated',
    if (action == 'inspect') ...['--last', '--summary'],
    if (action == 'invoke' || (journey && args[1] == 'run')) '--trace',
    ?requiredFlag,
    if (select) ...['--changed', '--analyze'],
  };
  final values = runtimeActions.contains(action)
      ? {
          '--workspace',
          '--origin',
          '--timeout',
          if (action == 'up') ...['--port', '--device'],
          '--function',
          if (action == 'up') '--approve-source',
          if (action != 'down') '--path',
        }
      : {
          '--worktree',
          '--profile',
          '--project',
          if (functions || action == 'plan') '--manifest',
          if (action == 'plan') ...['--functions', '--origin'],
          if (action != 'init' && !functions) ...['--config', '--link'],
          if (action == 'doctor') ...[
            '--appwlocal',
            '--check-policy',
            '--actor',
          ],
          if (action == 'inspect') '--run',
          if (journey) '--package',
          if (journey && args[1] != 'list') ...['--scenario', '--timeout'],
          if (journey && args[1] == 'run') '--capture-synthetic',
          if (select) ...['--base', '--suite'],
          if (action == 'verify') '--require-plan',
          if (select || action == 'rerun') ...['--timeout', '--dart-define'],
        };
  final options = <String, String>{if (journey) 'journey': args[1]};
  for (var i = journey || functions ? 2 : 1; i < args.length; i++) {
    final key = args[i];
    if (options.containsKey(key)) block(usage);
    if (flags.contains(key)) {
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
  if (!options.containsKey('--function') &&
      (options.containsKey('--approve-source') ||
          (action != 'invoke' && options.containsKey('--path'))))
    block('Select --function ID');
  if (action == 'plan' &&
      (options.containsKey('--manifest') || options.containsKey('--origin')) &&
      !options.containsKey('--functions')) {
    block('Use --manifest or --origin with --functions');
  }
  if (options.containsKey('--functions') &&
      options.keys.any(
        (key) => !const {
          '--functions',
          '--manifest',
          '--origin',
          '--worktree',
          '--project',
          '--profile',
          '--json',
        }.contains(key),
      )) {
    block('Plan functions separately from test suites');
  }
  final capture = options['--capture-synthetic'];
  if (capture != null &&
      !RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(capture)) {
    block('Expected a public synthetic capture name');
  }
  if (journey && args[1] != 'list' && !options.containsKey('--scenario')) {
    block('Supply --scenario NAME; use journey list to discover tests');
  }
  if (options.containsKey('--authenticated') &&
      !options.containsKey('--actor') &&
      (!stdin.hasTerminal || !stderr.hasTerminal)) {
    block('Choose --actor @saved or --actor ACCOUNT_ID');
  }
  if (options.containsKey('--actor') &&
          !options.containsKey('--authenticated') ||
      options.containsKey('--authenticated') &&
          (options.containsKey('--check-policy') ||
              options.containsKey('--profile') ||
              !options.containsKey('--config')))
    block(
      'Use doctor --authenticated [--actor ACCOUNT_ID|@saved] --config FILE separately from offline options',
    );
  if (action == 'inspect' &&
      options.containsKey('--last') == options.containsKey('--run')) {
    block('Select exactly one of --last or --run ID');
  }
  if (requiredFlag != null && !options.containsKey(requiredFlag)) block(usage);
  if (options.containsKey('--changed')
      ? options.containsKey('--suite')
      : options.containsKey('--base'))
    block('Use --changed [--base REF] or --suite NAMES');
  if ((options['--profile'] ?? 'offline') != 'offline')
    block('Only offline discovery is available');
  return options;
}

Future<Map<String, String>> checkout(String input) async {
  final path = Directory(input).resolveSymbolicLinksSync();
  if (!Directory(path).existsSync()) block('Expected a directory');
  Future<String> git(List<String> args) =>
      gitCommand(path, ['rev-parse', ...args]);
  final root = Directory(
    await git(['--show-toplevel']),
  ).resolveSymbolicLinksSync();
  if (path != root && !path.startsWith('$root/'))
    block('Git root does not contain the selected path');
  return {
    'path': path,
    'root': root,
    'commonDir': Directory(
      await git(['--path-format=absolute', '--git-common-dir']),
    ).resolveSymbolicLinksSync(),
    'revision': await git(['--verify', 'HEAD^{commit}']),
    'branch': await git(['--abbrev-ref', 'HEAD']),
  };
}
