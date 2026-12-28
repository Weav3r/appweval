import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'changes.dart';
import 'config.dart';
import 'evidence.dart';
import 'runner.dart';
import 'journey_evidence.dart';
import 'sandbox.dart';
import 'synthetic_capture.dart';

int statusCode(Object? outcome) => switch (outcome) {
  'passed' || 'detached' => 0,
  'failed' => 1,
  'blocked' || 'skipped' => 2,
  'cancelled' => 130,
  _ => 3,
};

Future<void> verify(
  String action,
  Map<String, String> options,
  Map<String, Object> report,
  Map<String, Map> specs,
  Map<String, Map> packages,
) async {
  final unified = action == 'run';
  final journey = unified || action == 'journey';
  final debug = journey && options['journey'] == 'debug';
  final trace = journey && options.containsKey('--trace');
  final captureName = options['--capture-synthetic'];
  final capture = journey && captureName != null
      ? SyntheticCapture(captureName)
      : null;
  final root = report['root'] as String;
  final config = report['config'] as String;
  final linked = report['linked'] as Map?;
  Evidence state() =>
      Evidence(root, config, linked?['path'], existing: action == 'rerun');
  final suites = {
    for (final entry in specs.entries)
      if (paths(entry.value['tests'] ?? const []).isNotEmpty)
        entry.key: entry.value,
  };
  if (suites.isEmpty) block('No focused suites declared');
  var selection = suites.keys.toSet();
  final previous = action == 'rerun' ? state().last() : null;
  final configHash = digest(readSmall(config));
  if (previous != null) {
    if (previous['mode'] == 'evaluation')
      block('Repeat this evaluation with run NAME');
    if (previous.containsKey('scenario'))
      block('Repeat this journey with journey run');
    if (previous['configHash'] != configHash)
      block('Configuration changed; review a fresh plan before verification');
    selection = {
      for (final item in previous['checks'])
        if (item['outcome'] != 'passed') item['suite'] as String,
    };
  } else if (options.containsKey('--suite')) {
    selection = options['--suite']!.split(',').toSet();
  } else if (options.containsKey('--changed')) {
    final changes = await changedFiles(root, options['--base'] ?? 'HEAD');
    selection = affected(suites, changes);
    report['changedFiles'] = changes.length;
  }
  if (selection.isEmpty || !suites.keys.toSet().containsAll(selection))
    block('No matching runnable suites');
  final analyze =
      previous?['analyze'] == true || options.containsKey('--analyze');
  final flutterSelected = selection.any(
    (s) => specs[s]!['runner'] == 'flutter',
  );
  final define =
      options['--dart-define'] ??
      (flutterSelected ? (previous?['define']) : null);
  if (define != null &&
      (analyze ||
          !RegExp(r'^EXPECTED_[A-Z_]{1,40}=[0-9]$').hasMatch(define) ||
          !flutterSelected))
    block('Expected a Flutter numeric test expectation');
  final client = journey
      ? selection.singleWhere(
          (name) => specs[name]!.containsKey('selectedJourney'),
        )
      : null;
  final selectedScenario = client == null
      ? null
      : specs[client]!['selectedJourney'] as JourneySpec;
  final seconds = int.tryParse(
    options['--timeout'] ??
        '${selectedScenario?.timeout ?? previous?['timeoutSeconds'] ?? 120}',
  );
  if (seconds == null || seconds < 1 || seconds > 900)
    block('Timeout must be 1 to 900 seconds');
  final sandboxes = <String, Sandbox>{};
  final checks = <Map<String, Object>>[];
  final plan = <Map>[];
  for (final name in selection) {
    final check = packages[name]!;
    final spec = specs[name]!;
    final scenario = name == client ? selectedScenario : null;
    final blockers = [...check['blockers'] as List];
    Sandbox? sandbox;
    if (check['outcome'] == 'passed') {
      try {
        sandbox = Sandbox(
          spec,
          check,
          define: define,
          analyze: analyze,
          journey: scenario != null,
          debug: debug,
          scenario: debug ? null : scenario,
          capture: scenario != null ? capture : null,
        );
      } on FormatException catch (e) {
        if (!journey || e.source != null) rethrow;
        blockers.add(e.message);
      }
    }
    final ready = sandbox != null;
    if (sandbox != null) sandboxes[name] = sandbox;
    plan.add({
      'suite': name,
      'root': check['root'],
      'runner': spec['runner'],
      'command': sandbox?.command,
      'blockers': blockers,
    });
    checks.add({
      'suite': name,
      'runner': spec['runner'],
      if (unified) 'phase': scenario == null ? 'readiness' : 'journey',
      'outcome': ready ? 'pending' : 'blocked',
      if (!ready)
        'reason': journey && blockers.isNotEmpty
            ? blockers.first
            : 'Prerequisites blocked; run doctor',
      if (debug)
        'debugTarget': spec['tests'].single
      else if (scenario != null)
        'test': spec['tests'].single,
      if (scenario != null && capture != null) 'requestedCapture': capture.name,
      if (scenario != null && scenario.actors.isNotEmpty)
        'declaredActors': scenario.actors,
      if (!debug && scenario != null && scenario.tracked)
        'stages': JourneyEvidence(scenario).describe(),
      if (sandbox != null) 'inputs': sandbox.fingerprint,
      for (final k in ['flutter', 'dart', 'go'])
        if (spec[k] != null) k: spec[k],
    });
  }
  report['plan'] = plan;
  report['effects'] =
      'Offline test sandbox: read-only sources and SDK, temporary build files, private evidence on execution.';
  final requiredPlan = options['--require-plan'];
  if (action == 'plan' || requiredPlan != null) {
    final pin = digest(
      jsonEncode([
        root,
        report['revision'],
        linked,
        config,
        configHash,
        checks,
        plan,
        seconds,
        define,
        analyze,
      ]),
    );
    if (action == 'plan') {
      if (sandboxes.length != selection.length) {
        exitCode = 2;
      } else {
        report['planId'] = pin;
      }
      return;
    }
    if (sandboxes.length != selection.length || pin != requiredPlan) {
      block('Plan changed; review the offline inputs again');
    }
  }
  final store = state();
  final id = store.begin();
  final repeat = [
    if (unified) ...[
      'run',
      options['--scenario']!,
      '--package',
      client!,
    ] else if (journey) ...[
      'journey',
      debug ? 'debug' : 'run',
      '--package',
      client!,
      '--scenario',
      options['--scenario']!,
    ] else ...[
      'verify',
      '--suite',
      selection.join(','),
    ],
    if (trace) '--trace',
    if (analyze) '--analyze',
    if (define != null) ...['--dart-define', define],
    '--timeout',
    '$seconds',
  ].join(' ');
  final run = <String, Object>{
    'version': 1,
    'id': id,
    'revision': report['revision']!,
    'profile': 'offline',
    'platform': Platform.operatingSystem,
    if (unified) 'mode': 'evaluation',
    if (journey) 'scenario': options['--scenario']!,
    if (trace) 'traceRequested': true,
    if (debug) 'debug': true,
    'configHash': configHash,
    'timeoutSeconds': seconds,
    'startedUtc': DateTime.now().toUtc().toIso8601String(),
    'analyze': analyze,
    'repeat': repeat,
    if (linked != null) 'linkedRevision': linked['revision'],
    if (define != null) 'define': define,
    if (previous != null) 'parent': previous['id'],
    'checks': checks,
    'outcome': 'interrupted',
    'cleanup': 'unknown',
  };
  final runner = Runner();
  final signals = [
    for (final signal in [ProcessSignal.sigint, ProcessSignal.sigterm])
      signal.watch().listen((_) => runner.cancel()),
  ];
  try {
    report['evidence'] = '${store.path}/$id';
    store.save(run);
    if (requiredPlan != null) stderr.writeln('APPWEVAL_RUN:$id');
    stderr.writeln(
      'Offline sandbox: ${selection.join(', ')}. Temporary writes only; saving private evidence.',
    );
    var stop = unified && sandboxes.length != checks.length;
    var started = 0;
    for (final check in checks) {
      final name = check['suite']! as String;
      final sandbox = sandboxes[name];
      if (sandbox == null) continue;
      if (runner.cancelled) {
        check['outcome'] = 'cancelled';
        continue;
      }
      if (stop) {
        check['outcome'] = 'skipped';
        check['reason'] = 'Required evaluation prerequisite did not pass';
        continue;
      }
      started++;
      stderr.writeln(
        '$name (${packages[name]!['root']}): ${sandbox.command.join(' ')}',
      );
      check['outcome'] = 'running';
      store.save(run);
      check.addAll(
        await runner.run(
          sandbox,
          Duration(seconds: seconds),
          analyze: analyze,
          traceRun: trace && sandbox.journey ? id : null,
          onProgress: (counts) {
            check.addAll(counts);
            store.save(run);
          },
        ),
      );
      if (unified && check['outcome'] != 'passed') stop = true;
      if (sandbox.journey && capture != null && check['outcome'] == 'passed') {
        check['screenshot'] = store.saveCapture(id, capture);
      }
      stderr.writeln(
        debug
            ? '$name: ${check['outcome']} (debug only)'
            : '$name: ${check['outcome']} (${check['passed']} passed, ${check['failed']} failed, ${check['skipped']} skipped)',
      );
      store.save(run);
    }
    final results = checks.map((c) => c['outcome']).toSet();
    run['outcome'] = [
      'cancelled',
      'error',
      'failed',
      'blocked',
      'skipped',
      'detached',
      'passed',
    ].firstWhere(results.contains);
    run['cleanup'] = switch (started) {
      0 => 'not required',
      _ when unified && started > 1 => 'sandboxes exited',
      _ => 'sandbox exited',
    };
    run['finishedUtc'] = DateTime.now().toUtc().toIso8601String();
    store.save(run, finalReport: true);
    report['run'] = run;
    exitCode = statusCode(run['outcome']);
  } finally {
    for (final signal in signals) {
      await signal.cancel();
    }
  }
}
