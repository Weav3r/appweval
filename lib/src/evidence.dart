import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'config.dart';
import 'synthetic_capture.dart';

String digest(String value) => sha256.convert(utf8.encode(value)).toString();

String _privateDir(String path) {
  final dir = Directory(path);
  if (!dir.existsSync()) {
    Process.runSync('/usr/bin/mkdir', [
      '-m',
      '700',
      '--',
      path,
    ], includeParentEnvironment: false);
  }
  if (!dir.existsSync() ||
      dir.resolveSymbolicLinksSync() != path ||
      (dir.statSync().mode & 0x1ff) != 0x1c0) {
    block('Expected a private, non-symlink state directory');
  }
  return path;
}

String privateState(String key, List<String> trees, {bool existing = false}) {
  final home = Platform.environment['HOME'];
  if (home == null ||
      !home.startsWith('/') ||
      Directory(home).resolveSymbolicLinksSync() != home)
    block('Private home required');
  final state = '$home/.local/state';
  for (final tree in trees) {
    if ('$state/appweval/'.startsWith('$tree/'))
      block('Evidence must be outside the checkout');
  }
  if (existing && !Directory('$state/appweval/$key').existsSync())
    block('No run for this checkout and configuration');
  for (final part in ['$home/.local', state]) {
    if (FileSystemEntity.isLinkSync(part)) block('Unsafe state path');
    Directory(part).createSync();
  }
  final base = _privateDir('$state/appweval');
  return _privateDir('$base/$key');
}

// Construct a new record rather than attempting to redact a private journal.
// Only inspect supplies this input, after Evidence.read validates the run ID.
Map<String, Object> monitorSummary(Map report) {
  const outcomes = {
    'passed',
    'failed',
    'blocked',
    'skipped',
    'error',
    'cancelled',
    'interrupted',
    'detached',
    'pending',
    'running',
    'timeout',
  };
  String status(Object? value) =>
      outcomes.contains(value) ? value as String : 'unknown';
  final run = report['run'] as Map?;
  if (run == null) return {'version': 1, 'outcome': status(report['outcome'])};
  final checks = run['checks'] as List;
  final cleanup = run['cleanup'];
  final runMode = run['debug'] == true
      ? 'debug'
      : run['scenario'] != null
      ? 'journey'
      : run['analyze'] == true
      ? 'analysis'
      : 'tests';
  Map<String, Object> details(Map check) {
    final mode = check['phase'] == 'readiness' ? 'tests' : runMode;
    final reason = check['reason'];
    Map<String, Object>? action;
    if (check case {
      'timeline': {'events': final List events},
    } when events.length <= 96) {
      for (final (index, event) in events.indexed) {
        if (event
            case {
              'kind': 'ui',
              'name': final String name,
              'number': final int step,
              'status': final String state,
            }
            when const {
                  'wait',
                  'gone',
                  'condition',
                  'tap',
                  'input',
                  'scroll',
                }.contains(name) &&
                step > 0 &&
                step < 10000 &&
                const {'started', 'passed', 'failed'}.contains(state)) {
          action = {'number': step, 'name': name, 'state': state};
          if (index + 1 == check['timeline']['firstFailed']) break;
        }
      }
    }
    final comparison = reason is String && check['outcome'] == 'failed'
        ? RegExp(r'^Expected: <([0-9])> Actual: <([0-9])>$').firstMatch(reason)
        : null;
    return {
      'mode': mode,
      // Only the paired harness records an independently matched local run.
      // An HTTP response or a consumer trace marker is not an execution.
      if ((mode, run['profile'], check['backend']) case (
        'journey',
        'offline',
        {
          'source': 'isolated-fixture',
          'executionId': final int execution,
          'archive': 'matched',
          'audit': 'matched',
          'attempt': 'matched',
          'output': 'verified',
          'settlement': 'completed' || 'unconfirmed',
        },
      ) when execution > 0)
        'paired': true,
      if (action != null) 'action': action,
      if (const {'flutter', 'dart', 'go'}.contains(check['runner']))
        'runner': check['runner'],
      // Only a locally reviewed description for this precise selection can match.
      'topic': digest(
        jsonEncode([
          run['configHash'],
          mode,
          check['suite'],
          mode == 'tests' ? null : run['scenario'],
          run['define'],
        ]),
      ),
      for (final key in ['passed', 'failed', 'skipped', 'durationMs'])
        if (check[key] case final int n when n >= 0 && n <= 100000000) key: n,
      if (comparison != null)
        'comparison': [int.parse(comparison[1]!), int.parse(comparison[2]!)],
      if (const {
        'Assertion failed',
        'Test error',
        'Compilation error',
        'Linux desktop build failed',
        'Journey assertion failed',
        'Journey teardown failed',
        'Required tests skipped',
      }.contains(reason))
        'diagnostic': reason,
    };
  }

  return {
    'version': 1,
    'project': digest(report['commonDir']).substring(0, 12),
    'worktree': digest(report['root']).substring(0, 12),
    'id': run['id'],
    'outcome': status(run['outcome']),
    'cleanup':
        const {
          'sandbox exited',
          'sandboxes exited',
          'not required',
        }.contains(cleanup)
        ? cleanup
        : 'unknown',
    'checks': [
      for (final (index, check) in checks.indexed)
        {
          'number': index + 1,
          'outcome': status(check is Map ? check['outcome'] : null),
          if (check is Map) ...details(check),
          if (check case {
            'timeline': {'firstFailed': final int n},
          } when n > 0 && n <= 96)
            'firstFailedEvent': n,
        },
    ],
  };
}

class Evidence {
  final String path;
  static final _id = RegExp(r'^\d{16}-[0-9a-f]{12}$');
  static const maxBytes = 65536;
  Evidence._(this.path);

  factory Evidence(
    String root,
    String config,
    String? linked, {
    bool existing = false,
  }) {
    final key = digest(jsonEncode([root, config, linked]));
    return Evidence._(privateState(key, [root, ?linked], existing: existing));
  }

  List<String> _ids() =>
      Directory(path)
          .listSync(followLinks: false)
          .whereType<Directory>()
          .map((d) => d.path.split('/').last)
          .where(_id.hasMatch)
          .toList()
        ..sort();

  Map last() {
    final ids = _ids();
    if (ids.isEmpty) block('No run for this checkout and configuration');
    return read(ids.last);
  }

  Map read(String id) {
    if (!_id.hasMatch(id)) block('Invalid run identifier');
    final file = File(local(path, '$id/run.json'));
    if (!file.existsSync())
      block('Run unavailable or interrupted before first journal write');
    final data = jsonDecode(readSmall(file.path));
    if (data is! Map ||
        data['version'] != 1 ||
        data['id'] != id ||
        data['checks'] is! List)
      block('Invalid run journal');
    return data;
  }

  String begin() {
    final ids = _ids();
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 7))
        .microsecondsSinceEpoch;
    for (var i = 0; i < ids.length; i++) {
      final id = ids[i];
      if (i >= ids.length - 19 && int.parse(id.split('-').first) >= cutoff)
        continue;
      final dir = Directory('$path/$id');
      final files = dir.listSync(followLinks: false);
      if (files.any(
        (f) =>
            f is! File ||
            ![
              'run.json',
              'summary.md',
              'run.json.tmp',
              'summary.md.tmp',
              'synthetic.png',
              'synthetic.png.tmp',
            ].contains(f.path.split('/').last),
      ))
        continue;
      if (files.any(
        (f) => DateTime.now().difference(f.statSync().modified).inMinutes < 60,
      ))
        continue;
      for (final file in files) {
        file.deleteSync();
      }
      dir.deleteSync();
    }
    if (_ids().length >= 20)
      block('Private run budget reached; wait for older runs to expire');
    final random = Random.secure();
    final suffix = List.generate(
      6,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final id = '${DateTime.now().microsecondsSinceEpoch}-$suffix';
    _privateDir('$path/$id');
    return id;
  }

  void _atomic(String id, String name, List<int> content) {
    if (!_id.hasMatch(id)) block('Invalid run identifier');
    final tmp = File('$path/$id/$name.tmp')..createSync(exclusive: true);
    if (Process.runSync('/usr/bin/chmod', [
          '600',
          tmp.path,
        ], includeParentEnvironment: false).exitCode !=
        0) {
      throw FileSystemException('Cannot protect evidence');
    }
    tmp.writeAsBytesSync(content, flush: true);
    tmp.renameSync('$path/$id/$name');
  }

  Map<String, Object> saveCapture(String id, SyntheticCapture capture) {
    final bytes = capture.png();
    if (bytes.length > 1024 * 1024) block('Synthetic image size exceeded');
    _atomic(id, 'synthetic.png', bytes);
    return {
      'file': 'synthetic.png',
      'width': capture.width,
      'height': capture.height,
      'bytes': bytes.length,
      'sha256': sha256.convert(bytes).toString(),
    };
  }

  void save(Map report, {bool finalReport = false}) {
    final id = report['id'] as String;
    void atomic(String name, String content) {
      final bytes = utf8.encode(content);
      if (bytes.length > maxBytes) block('Run report size exceeded');
      _atomic(id, name, bytes);
    }

    if (finalReport) {
      final summary = StringBuffer(
        '# Offline checks: ${report['outcome']}\n\nRun `$id` at `${report['revision']}`. Cleanup: ${report['cleanup']}.\n\n',
      );
      for (final check in report['checks']) {
        if (check['phase'] != null) summary.writeln('### ${check['phase']}');
        final counts = report['debug'] == true
            ? 'debug only, not a test result'
            : report['analyze'] == true
            ? 'analysis'
            : '${check['passed'] ?? 0} passed, ${check['failed'] ?? 0} failed, ${check['skipped'] ?? 0} skipped';
        summary.writeln(
          '- ${check['suite']}: ${check['outcome']} ($counts, ${check['durationMs'] ?? 0} ms) ${check['reason'] ?? ''}',
        );
        final backend = check['backend'];
        if (backend is Map && backend['source'] == 'isolated-fixture') {
          summary.writeln(
            '  - Offline fixture: request #${backend['request']} → archive execution #${backend['executionId']}. Audit and worker attempt matched. Output verified.',
          );
          summary.writeln(
            '  - Queue settlement: ${backend['settlement']}${backend['cause'] == null ? '' : ' (${backend['cause']})'}.',
          );
        }
        final steps = check['debugSteps'];
        if (steps is List) {
          for (final step in steps) {
            summary.writeln('  - ${step['action']}: ${step['state']}');
          }
        }
        final timeline = check['timeline'];
        if (timeline is Map) {
          summary.writeln(
            '  - Journey timeline (runner arrival order, milliseconds):',
          );
          for (final (index, event) in (timeline['events'] as List).indexed) {
            final n = index + 1;
            final mark = n == timeline['firstFailed']
                ? ' **first failure**'
                : n == timeline['lastPassed']
                ? ' **last passed**'
                : '';
            final number = event['number'] == null
                ? ''
                : ' #${event['number']}';
            final origin = event['tapStep'] == null
                ? ''
                : ' from tap #${event['tapStep']}';
            final link = event['link'] == null ? '' : ' (${event['link']})';
            summary.writeln(
              '    - $n. +${event['ms']} ms · test ${event['test']} · ${event['kind']}$number `${event['name']}`: ${event['status']}$origin$link$mark',
            );
          }
          if (timeline['invalidMarkers'] == true)
            summary.writeln('    - Invalid trace markers ignored.');
          if (timeline['truncated'] == true)
            summary.writeln('    - Event limit reached.');
          if (timeline['unfinished'] != null)
            summary.writeln(
              '    - Unfinished events: ${timeline['unfinished']}',
            );
        }
        if (check['screenshot'] != null) {
          summary.writeln(
            '  - Private synthetic widget: `synthetic.png` (capture omitted from repeat command)',
          );
        }
        final actors = check['declaredActors'];
        if (actors is Map) {
          for (final role in actors.entries) {
            summary.writeln(
              '  - Declared operations for `${role.key}` (unverified): ${(role.value as List).join(', ')}',
            );
          }
        }
        final stages = check['stages'];
        if (stages is Map) {
          summary.writeln('  - Consumer-reported body: ${stages['body']}');
          for (final phase in ['prerequisites', 'assertions', 'teardown']) {
            if (stages[phase] == null) continue;
            for (final entry in (stages[phase] as Map).entries) {
              summary.writeln('  - $phase `${entry.key}`: ${entry.value}');
            }
          }
          if (stages['invalid'] == true)
            summary.writeln('  - Invalid stage evidence');
        }
      }
      summary.writeln(
        '\nRepeat with the same checkout and config: `${report['repeat']}`.',
      );
      if (report['parent'] != null)
        summary.writeln('\nPrevious run: `${report['parent']}`.');
      atomic('summary.md', summary.toString());
    }
    atomic('run.json', jsonEncode(report));
  }
}
