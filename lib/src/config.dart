import 'dart:io';
import 'package:yaml/yaml.dart';

Never block(String reason) => throw FormatException(reason);

// Paths from a checkout are always relative to the operator-selected root.
String relative(Object? value, {bool root = false}) {
  if (root && value == '.') return '.';
  if (value is! String ||
      value.length > 512 ||
      value
          .split('/')
          .any((s) => !RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$').hasMatch(s))) {
    block('Unsafe relative path');
  }
  return value;
}

String appwriteRelative(Object? input, {bool root = false}) => relative(
  input is String && input.startsWith('./') ? input.substring(2) : input,
  root: root,
);

String appwriteJsonPath(Object? input) {
  final path = appwriteRelative(input);
  if (!path.endsWith('.json') || path.split('/').last == 'appwrite.json') {
    block('Expected a local, non-legacy Appwrite JSON file');
  }
  return path;
}

String local(String base, String path) {
  if (path == '.') return base;
  var current = base;
  for (final part in path.split('/')) {
    current = '$current/$part';
    if (FileSystemEntity.isLinkSync(current))
      block('Symlink in project metadata or package path');
  }
  return current;
}

String readSmall(String path, {int limit = 65536}) {
  if (!FileSystemEntity.isFileSync(path) || File(path).lengthSync() > limit) {
    block('Missing, oversized or irregular metadata file');
  }
  return File(path).readAsStringSync();
}

Map fields(Object? value, Set<String> allowed) {
  if (value is! Map || value.keys.any((key) => !allowed.contains(key))) {
    block('Unknown or unsupported configuration field');
  }
  return value;
}

bool version(Object? value) =>
    value is String && RegExp(r'^\d+\.\d+\.\d+$').hasMatch(value);

List<String> paths(Object? value) {
  if (value is! List || value.length > 100) block('Expected a path list');
  return value.map((e) => relative(e)).toList();
}

typedef DevelopmentLink = ({String project, String config});

class JourneySpec {
  final String test;
  final int? timeout;
  final List<String> readinessSuites, prerequisites, assertions, teardown;
  final Map<String, List<String>> actors;
  JourneySpec._(
    this.test,
    this.timeout,
    this.readinessSuites,
    this.prerequisites,
    this.assertions,
    this.teardown,
    this.actors,
  );

  bool get tracked =>
      prerequisites.isNotEmpty || assertions.isNotEmpty || teardown.isNotEmpty;
  // Preserve the original two-part signature for older copies of the helper.
  String get signature => [
    prerequisites,
    if (assertions.isNotEmpty) assertions,
    teardown,
  ].map((names) => names.join(',')).join(':');

  factory JourneySpec.parse(Object? value) {
    final config = value is String
        ? {'test': value}
        : fields(value, {
            'test',
            'timeoutSeconds',
            'actors',
            'readinessSuites',
            'prerequisites',
            'assertions',
            'teardown',
          });
    final path = relative(config['test']);
    if (!path.startsWith('integration_test/') || !path.endsWith('_test.dart')) {
      block('Invalid journey test');
    }
    final timeout = config['timeoutSeconds'];
    if (config.containsKey('timeoutSeconds') &&
        (timeout is! int || timeout < 1 || timeout > 900))
      block('Invalid journey deadline');
    final label = RegExp(r'^[a-z][a-z0-9_-]{0,31}$');
    List<String> labels(Object? values) {
      if (values is! List ||
          values.isEmpty ||
          values.length > 16 ||
          values.any((v) => v is! String || !label.hasMatch(v)) ||
          values.toSet().length != values.length)
        block('Invalid journey check names');
      return List<String>.unmodifiable(values);
    }

    List<String> names(String key) =>
        config.containsKey(key) ? labels(config[key]) : const [];
    final actors = <String, List<String>>{};
    if (config.containsKey('actors')) {
      final roles = config['actors'];
      if (roles is! Map || roles.isEmpty || roles.length > 16)
        block('Invalid journey actors');
      for (final entry in roles.entries) {
        if (entry.key is! String || !label.hasMatch(entry.key))
          block('Invalid journey role');
        actors[entry.key] = labels(entry.value);
      }
    }
    final readiness = paths(config['readinessSuites'] ?? const []);
    if (readiness.toSet().length != readiness.length)
      block('Duplicate readiness suite');
    return JourneySpec._(
      path,
      timeout as int?,
      readiness,
      names('prerequisites'),
      names('assertions'),
      names('teardown'),
      Map.unmodifiable(actors),
    );
  }
}

Map<String, Map> loadConfig(
  String path, {
  bool execution = false,
  void Function(DevelopmentLink)? onDevelopment,
}) {
  final text = readSmall(path);
  Object? yaml;
  try {
    yaml = loadYaml(text);
  } catch (_) {
    block('Invalid YAML'); // Parser exceptions may contain private input.
  }
  final config = fields(yaml, {'version', 'profiles', 'packages', 'appwrite'});
  if (config.containsKey('appwrite')) {
    final link = fields(config['appwrite'], {'project', 'config'});
    final project = link['project'];
    if (project is! String ||
        !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,35}$').hasMatch(project))
      block('Invalid development project');
    final base = relative(link['config']);
    onDevelopment?.call((project: project, config: base));
  }
  if (config['version'] is! int || config['version'] != 1)
    block('Expected config version 1');
  final profiles = fields(config['profiles'], {'offline'});
  final capabilities = profiles['offline'];
  if (capabilities is! List ||
      !capabilities.contains('inspect') ||
      capabilities.any((v) => v != 'inspect' && v != 'test') ||
      capabilities.toSet().length != capabilities.length) {
    block('Invalid offline capabilities');
  }
  if (execution && !capabilities.contains('test')) {
    block('Offline tests are not enabled by this configuration');
  }
  final packages = config['packages'];
  if (packages is! Map || packages.isEmpty || packages.length > 32)
    block('Expected 1 to 32 packages');
  final result = <String, Map>{};
  final roots = <String>{};
  for (final entry in packages.entries) {
    final name = entry.key;
    if (name is! String || !RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(name))
      block('Invalid package name');
    final p = fields(entry.value, {
      'root',
      'runner',
      'flutter',
      'dart',
      'tests',
      'journeys',
      'generated',
      'entrypoint',
      'changes',
      'dependencies',
      'go',
      'linked',
      'optional',
    });
    final root = relative(p['root'], root: true);
    for (final flag in ['linked', 'optional']) {
      if (p.containsKey(flag) && p[flag] is! bool)
        block('Expected boolean flag');
    }
    if (!roots.add('${p['linked'] == true}:$root'))
      block('Ambiguous package root');
    if (!['flutter', 'dart', 'go'].contains(p['runner']))
      block('Unsupported runner');
    final go = p['runner'] == 'go';
    if (go &&
        (!version(p['go']) ||
            p.containsKey('flutter') ||
            p.containsKey('dart') ||
            p.containsKey('entrypoint') ||
            p.containsKey('dependencies')))
      block('Expected isolated Go package with an exact version');
    if (!go && p.containsKey('go')) block('Unexpected Go pin');
    paths(p['changes'] ?? const []);
    paths(p['dependencies'] ?? const []);
    if (p.containsKey('flutter') || p.containsKey('dart')) {
      if (!version(p['flutter']) || !version(p['dart']))
        block('Expected exact Flutter and Dart versions');
    }
    if (p.containsKey('entrypoint') &&
        !relative(p['entrypoint']).endsWith('.dart'))
      block('Expected Dart entrypoint');
    for (final test in paths(p['tests'] ?? const [])) {
      if (go) {
        if (test.contains('/') || !test.endsWith('_test.go'))
          block('Expected a focused Go test file');
        continue;
      }
      if (!test.startsWith('test/') ||
          !test.endsWith('_test.dart') ||
          test.startsWith('test/integration/'))
        block('Expected focused test path');
    }
    paths(p['generated'] ?? const []);
    result[name] = p;
    if (p.containsKey('journeys')) {
      final aliases = p['journeys'];
      if (p['runner'] != 'flutter' ||
          aliases is! Map ||
          aliases.isEmpty ||
          aliases.length > 100)
        block('Invalid Flutter journey aliases');
      final journeys = <String, JourneySpec>{};
      final tests = <String>{};
      for (final alias in aliases.entries) {
        final scenario = JourneySpec.parse(alias.value);
        if (alias.key is! String ||
            !RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(alias.key) ||
            !tests.add(scenario.test))
          block('Invalid journey alias');
        journeys[alias.key] = scenario;
      }
      result[name] = {...p, 'journeys': journeys};
    }
  }
  for (final package in result.entries) {
    for (final spec
        in (package.value['journeys'] as Map? ?? const {}).values
            .cast<JourneySpec>()) {
      for (final name in spec.readinessSuites) {
        if (name == package.key ||
            paths(result[name]?['tests'] ?? const []).isEmpty) {
          block(
            'Readiness requires a different declared suite with focused tests',
          );
        }
      }
    }
  }
  if (result.values.every((p) => p['optional'] == true))
    block('At least one required package is needed');
  return result;
}
