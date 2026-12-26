import 'dart:io';
import 'config.dart';

// Scenarios are existing integration_test files, never commands from YAML.
typedef Journey = ({
  String package,
  String name,
  JourneySpec spec,
  String? debugTarget,
});

List<Journey> discoverJourneys(
  Map<String, Map> specs,
  String root,
  String? linked,
  String? package,
) {
  final found = <Journey>[];
  for (final entry in specs.entries) {
    if (package != null && entry.key != package) continue;
    final spec = entry.value;
    if (spec['runner'] != 'flutter') continue;
    final base = spec['linked'] == true ? linked : root;
    if (base == null) block('Select linked source with --link');
    final dir = Directory(local(local(base, spec['root']), 'integration_test'));
    final aliases = <String, String>{
      for (final e in (spec['journeys'] as Map? ?? const {}).entries)
        (e.value as JourneySpec).test: e.key,
    };
    if (!dir.existsSync()) {
      if (aliases.isNotEmpty) block('Missing configured journey');
      continue;
    }
    final names = <String>{};
    for (final file in dir.listSync(recursive: true, followLinks: false)) {
      if (file is! File || !file.path.endsWith('_test.dart')) continue;
      final path = relative(file.path.substring(dir.path.length + 1));
      final test = 'integration_test/$path';
      final name =
          aliases.remove(test) ??
          path.substring(0, path.length - '_test.dart'.length);
      if (name.isEmpty || !names.add(name)) block('Ambiguous journey scenario');
      final scenario = spec['journeys']?[name] as JourneySpec?;
      final debug = test.replaceFirst(RegExp(r'_test\.dart$'), '_debug.dart');
      final companion = '${dir.parent.path}/$debug';
      found.add((
        debugTarget:
            FileSystemEntity.typeSync(companion, followLinks: false) ==
                FileSystemEntityType.file
            ? debug
            : null,
        package: entry.key,
        name: name,
        spec: scenario ?? JourneySpec.parse(test),
      ));
      if (found.length > 100) block('Too many integration tests');
    }
    if (aliases.isNotEmpty) block('Missing configured journey');
  }
  found.sort(
    (a, b) => '${a.package}/${a.name}'.compareTo('${b.package}/${b.name}'),
  );
  return found;
}
