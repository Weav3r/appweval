import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/config.dart';
import 'package:appweval/src/diagnostics.dart';
import 'package:appweval/src/evidence.dart' show digest;
import 'package:appweval/src/runner.dart';
import 'package:appweval/src/sandbox.dart';
import 'package:appweval/src/scoring.dart';
import 'package:crypto/crypto.dart';

// Read objects from the operator's repository. Never checkout a submission,
// consult its attributes/filters, or use its config, tests or package metadata.
List<int> git(List<String> args) {
  final result = Process.runSync(
    '/usr/bin/git',
    ['--no-replace-objects', ...args],
    includeParentEnvironment: false,
    environment: const {
      'GIT_CONFIG_NOSYSTEM': '1',
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_NO_LAZY_FETCH': '1',
      'GIT_TERMINAL_PROMPT': '0',
    },
    stdoutEncoding: null,
    stderrEncoding: null,
  );
  if (result.exitCode != 0) block('Git object or ancestry check failed');
  return result.stdout as List<int>;
}

String revision(Object? value) {
  if (value is! String ||
      !RegExp(r'^[a-f0-9]{40}$').hasMatch(value) ||
      utf8.decode(git(['cat-file', '-t', value])).trim() != 'commit')
    block('Expected full commit ID');
  return value;
}

void require(bool condition) {
  if (!condition) block('Invalid comparison inputs');
}

Map<String, String> blobs(String commit, List<String> inputs) {
  final entries = utf8
      .decode(git(['ls-tree', '-rz', commit, '--', ...inputs]))
      .split('\x00');
  final files = <String, String>{};
  for (final entry in entries.where((e) => e.isNotEmpty)) {
    final match = RegExp(
      r'^100644 blob ([a-f0-9]{40})\t(.+)$',
    ).firstMatch(entry);
    if (match == null) block('Only regular source files are accepted');
    files[relative(match[2])] = match[1]!;
  }
  return files;
}

Future<String> hashFile(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

Future<void> main(List<String> args) async {
  final report = <String, Object>{'version': 1, 'mode': 'offline-comparison'};
  Directory? staging;
  var phase = 'policy';
  try {
    require(args.length == 3 && !Platform.resolvedExecutable.endsWith('/dart'));
    final text = readSmall(args.first);
    final policy = fields(jsonDecode(text), {
      'version',
      'baseline',
      'flutter',
      'frameworkRevision',
      'dart',
      'editable',
      'checks',
    });
    require(
      policy['version'] == 1 &&
          version(policy['flutter']) &&
          version(policy['dart']),
    );
    final baseline = revision(policy['baseline']);
    final commits = [baseline, revision(args[1]), revision(args[2])];
    require(commits[1] != commits[2]);
    final editable = paths(policy['editable']).toSet();
    final checks = policy['checks'] as Map;
    require(checks.isNotEmpty && editable.isNotEmpty);
    final inputs = <String>{};
    final roots = <String>{};
    for (final entry in checks.entries) {
      require(RegExp(r'^[a-z][a-z0-9-]{0,48}$').hasMatch(entry.key));
      final spec = fields(entry.value, {
        'runner',
        'root',
        'tests',
        'dependencies',
        'expected',
      });
      final root = relative(spec['root']);
      roots.add(root);
      require(
        ['flutter', 'dart'].contains(spec['runner']) &&
            spec['expected'] is int &&
            spec['expected'] > 0,
      );
      final tests = paths(spec['tests']);
      require(
        tests.isNotEmpty &&
            tests.every(
              (t) => t.startsWith('test/') && t.endsWith('_test.dart'),
            ),
      );
      for (final dir in [
        root,
        for (final dep in paths(spec['dependencies'] ?? [])) '$root/$dep',
      ]) {
        inputs.addAll(['$dir/lib', '$dir/pubspec.yaml', '$dir/pubspec.lock']);
      }
      inputs.add('$root/test');
    }
    final files = blobs(baseline, inputs.toList());
    require(
      editable.every(
        (p) =>
            files.containsKey(p) &&
            roots.any((r) => p.startsWith('$r/lib/')) &&
            p.endsWith('.dart'),
      ),
    );
    phase = 'candidate scope';
    final variants = <Map<String, String>>[files];
    for (final commit in commits.skip(1)) {
      git(['merge-base', '--is-ancestor', baseline, commit]);
      final changed = utf8
          .decode(
            git([
              'diff-tree',
              '--no-renames',
              '--no-ext-diff',
              '--no-textconv',
              '-r',
              '--name-only',
              '-z',
              baseline,
              commit,
            ]),
          )
          .split('\x00');
      require(changed.every((p) => p.isEmpty || editable.contains(p)));
      final replacements = blobs(commit, editable.toList());
      require(
        replacements.length == editable.length &&
            replacements.keys.every(editable.contains),
      );
      variants.add({...files, ...replacements});
    }
    phase = 'toolchain';
    final sdk =
        '${Platform.environment['HOME']}/fvm/versions/${policy['flutter']}';
    final dart = '$sdk/bin/cache/dart-sdk';
    final framework = metadata('$sdk/bin/cache/flutter.version.json');
    require(
      framework['frameworkVersion'] == policy['flutter'] &&
          framework['frameworkRevision'] == policy['frameworkRevision'] &&
          readSmall('$dart/version').trim() == policy['dart'],
    );
    final restored = <String, String>{};
    for (final root in roots) {
      final path = '$root/.dart_tool/package_config.json';
      final config = readSmall(
        local(Directory.current.path, path),
        limit: 2 * 1024 * 1024,
      );
      final data = jsonDecode(config);
      require(
        data['configVersion'] == 2 &&
            data['generatorVersion'] == policy['dart'],
      );
      restored[path] = config;
      final graph = '$root/.dart_tool/package_graph.json';
      if (File(local(Directory.current.path, graph)).existsSync()) {
        restored[graph] = readSmall(graph, limit: 2 * 1024 * 1024);
      }
    }
    final pins = {
      'evaluator': await hashFile(Platform.resolvedExecutable),
      'policy': digest(text),
      'baseline': baseline,
      'restored': digest(jsonEncode(restored)),
      'framework': policy['frameworkRevision'],
      'dart': policy['dart'],
      'dartBinary': await hashFile('$dart/bin/dart'),
      'flutterTools': await hashFile('$sdk/bin/cache/flutter_tools.snapshot'),
    };
    report['pins'] = pins;
    report['criteria'] = digest(jsonEncode(pins));
    phase = 'staging';
    final temp = staging = Directory.systemTemp.createTempSync(
      'appweval-score-',
    );
    final results = <Map<String, Object>>[];
    report['results'] = results;
    for (final (index, variant) in variants.indexed) {
      final base = '${temp.path}/$index';
      for (final entry in variant.entries) {
        final size = int.parse(
          utf8.decode(git(['cat-file', '-s', entry.value])).trim(),
        );
        require(size <= 32 * 1024 * 1024);
        File('$base/${entry.key}')
          ..createSync(recursive: true)
          ..writeAsBytesSync(git(['cat-file', 'blob', entry.value]));
      }
      for (final entry in restored.entries) {
        File('$base/${entry.key}')
          ..createSync(recursive: true)
          ..writeAsStringSync(entry.value);
      }
      final scores = <String, Map<String, Object>>{};
      final result = <String, Object>{
        'role': ['baseline', 'A', 'B'][index],
        'revision': commits[index],
        'checks': scores,
      };
      results.add(result);
      phase = 'sandbox';
      for (final entry in checks.entries) {
        final spec = entry.value as Map;
        final expected = spec['expected'] as int;
        final sandbox = Sandbox(spec, {
          'root': '$base/${spec['root']}',
          'sdk': sdk,
        });
        final attempts = <Map<String, Object>>[];
        for (var i = 0; i < 2; i++) {
          final outcome = await Runner().run(
            sandbox,
            const Duration(seconds: 120),
          );
          attempts.add({...outcome, 'cleanup': 'sandbox exited'});
          final score = scoreCheck(expected, attempts);
          scores[entry.key] = {...score, 'inputs': sandbox.fingerprint};
          if (score['outcome'] != 'failed') break;
        }
      }
      result['outcome'] = verdict(
        scores.values.map((s) => s['outcome'] as String),
      );
      if (index == 0 && result['outcome'] != 'passed') {
        phase = 'baseline';
        block('Baseline not green');
      }
    }
    report['outcome'] = verdict(
      results.skip(1).map((r) => r['outcome'] as String),
    );
    exitCode = switch (report['outcome']) {
      'passed' => 0,
      'failed' => 1,
      _ => 2,
    };
  } catch (_) {
    report['outcome'] = 'blocked';
    report['blocker'] = phase;
    exitCode = 2;
  } finally {
    if (staging != null) {
      try {
        staging.deleteSync(recursive: true);
        report['staging'] = 'removed';
      } on FileSystemException {
        report['staging'] = 'cleanup failed';
        report['outcome'] = 'blocked';
        exitCode = 3;
      }
    }
    stdout.writeln(jsonEncode(report));
  }
}
