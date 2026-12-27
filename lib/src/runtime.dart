import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'function_discovery.dart';
import 'appwlocal.dart';
import 'config.dart';
import 'evidence.dart';

// One short-lived lock serializes action transitions, including across CLIs.
// Reservations outlive the process. Uncertain ownership never expires to free.
class Leases {
  final String dir;
  late final RandomAccessFile lock;
  late final File file;
  final items = <Map>[];
  Leases(this.dir) {
    lock = File(local(dir, 'lock')).openSync(mode: FileMode.append);
    try {
      lock.lockSync();
    } on FileSystemException {
      lock.closeSync();
      block('Another runtime operation is in progress');
    }
    file = File(local(dir, 'leases.json'));
    if (file.existsSync()) {
      final list = jsonDecode(readSmall(file.path));
      if (list is! List || list.any((e) => e is! Map))
        block('Invalid runtime lease registry');
      items.addAll(list.cast<Map>());
    }
  }
  void save() {
    final tmp = File('${file.path}.$pid.tmp')..createSync(exclusive: true);
    tmp.writeAsStringSync(jsonEncode(items), flush: true);
    tmp.renameSync(file.path);
  }

  void reserve(Map lease) {
    if (items.length >= 64) block('Too many outstanding leases');
    for (final other in items) {
      for (final key in ['id', 'source', 'port', 'device']) {
        if (lease[key] != null && lease[key] == other[key])
          block('Conflicting runtime lease: $key');
      }
    }
    items.add(lease);
    save();
  }

  void release(Map lease) {
    items.remove(lease);
    save();
  }
}

// Only a dedicated, credential-free export is eligible. The dashboard's
// standard start uses the manifest on disk, not a prebuilt bundle.
RuntimeFunction _consumer(
  String directory,
  String id,
  String origin,
  String route, {
  required bool starting,
}) {
  if (!RegExp(r'^/(?:[a-zA-Z0-9_-]+(?:/[a-zA-Z0-9_-]+)*)?$').hasMatch(route) ||
      route.length > 160)
    block('Expected a simple read-only GET path');
  final root = Directory(directory).resolveSymbolicLinksSync();
  final modern = local(root, 'appwrite.config.json');
  final legacy = local(root, 'appwrite.json');
  if (File(modern).existsSync() && File(legacy).existsSync()) {
    block('Use a dedicated runtime export with one manifest');
  }
  final manifest = File(modern).existsSync() ? modern : legacy;
  final inventory = readFunctionManifest(manifest);
  fields(inventory.config, {'functions'});
  final fn = inventory.functions[id];
  if (fn == null) block('Unknown function ID');
  final row = (inventory.config['functions'] as List).singleWhere(
    (f) => f[r'$id'] == id,
  );
  fields(row, {
    r'$id',
    'name',
    'runtime',
    'path',
    'entrypoint',
    'timeout',
    'commands',
  });
  if (!const {null, '', 'dart pub get'}.contains(row['commands'])) {
    block('Unsupported build command in local runtime export');
  }
  final seconds = row['timeout'] ?? 15;
  if (seconds is! int || seconds < 1 || seconds > 3600)
    block('Invalid function timeout');
  final path = fn['path'] as String;
  if (path == '.' ||
      fn['sourcePresent'] != true ||
      fn['entrypointPresent'] != true)
    block('Expected separate function directory and declared entrypoint');
  if (FileSystemEntity.typeSync('$root/.env', followLinks: false) !=
      FileSystemEntityType.notFound)
    block('Environment files are not allowed');
  final source = local(root, path);
  final hashes = <String, String>{};
  var size = 0;
  void scan(Directory folder) {
    for (final file in folder.listSync(followLinks: false)) {
      final name = file.path.substring(source.length + 1);
      if (name == '.appwrite' && !starting && file is Directory) continue;
      if (file is Link ||
          file.path.endsWith('/api_config/appwrite.json') ||
          RegExp(
            r'(^|/)(\.|credentials|secrets)|\.(pem|key|p12|jks|log)$',
            caseSensitive: false,
          ).hasMatch(name))
        block('Unsafe runtime input');
      if (file is Directory) {
        scan(file);
        continue;
      }
      if (file is! File ||
          hashes.length >= 4096 ||
          (size += file.lengthSync()) > 64 * 1024 * 1024)
        block('Invalid or oversized runtime input');
      hashes[name] = sha256.convert(file.readAsBytesSync()).toString();
    }
  }

  scan(Directory(source));
  final pin = digest(
    jsonEncode([
      origin,
      manifest,
      inventory.text,
      id,
      route,
      for (final key in hashes.keys.toList()..sort()) [key, hashes[key]],
    ]),
  );
  return RuntimeFunction(
    root,
    id,
    path,
    fn['runtime'] as String,
    fn['entrypoint'] as String,
    pin,
    false,
    route: route,
    seconds: seconds,
  );
}

Future<void> runtimeCommand(
  String action,
  Map<String, String> options,
  Map<String, Object> report,
) async {
  final origin = options['--origin'];
  final directory = options['--workspace'];
  if (origin == null || directory == null)
    block(
      'Specify --origin and --workspace for a dedicated synthetic dashboard',
    );
  final function = options['--function'];
  RuntimeFunction load({bool starting = false}) => function == null
      ? RuntimeFunction.example(directory, starting: starting)
      : _consumer(
          directory,
          function,
          origin,
          options['--path'] ?? '/health',
          starting: starting,
        );
  final example = load(starting: action == 'up');
  if (function != null &&
      action == 'up' &&
      options['--approve-source'] != example.fingerprint)
    block('Review status and supply the exact --approve-source fingerprint');
  void recheck({bool starting = false}) {
    if (function != null &&
        load(starting: starting).fingerprint != example.fingerprint)
      block('Function changed during operation');
  }

  final seconds = int.tryParse(options['--timeout'] ?? '90');
  if (seconds == null || seconds < 1 || seconds > 300)
    block('Expected timeout of 1 to 300 seconds');
  final requested = options['--port'];
  final port = int.tryParse(requested ?? '');
  if (requested != null && (port == null || port < 1024 || port > 65535))
    block('Invalid runtime port');
  final device = options['--device'];
  if (device != null && !RegExp(r'^[a-zA-Z0-9_.:-]{1,64}$').hasMatch(device))
    block('Invalid device lease');
  final path =
      example.route ?? options['--path'] ?? (example.smoke ? '/' : '/check');
  if (function == null &&
      !(example.smoke
              ? ['/', '/error', '/large?kb=128']
              : ['/health', '/check'])
          .contains(path))
    block('Unapproved synthetic route');
  final dashboard = Dashboard(origin, example, Duration(seconds: seconds));
  final leases = Leases(privateState('runtime', [example.root]));
  final source = digest('${example.root}/${example.path}');
  final output = dashboard.output;
  report['profile'] = 'synthetic-loopback';
  output.addAll({
    'function': example.id,
    'entrypoint': example.entrypoint,
    'fingerprint': example.fingerprint,
    if (function != null) 'route': path,
  });
  try {
    final fn = await dashboard.state();
    final active = fn['status'] != 'stopped' && fn['status'] != 'failed';
    final lease = leases.items
        .where(
          (l) =>
              l['origin'] == origin &&
              l['workspace'] == dashboard.workspace &&
              l['id'] == example.id &&
              l['source'] == source,
        )
        .firstOrNull;
    output['ownership'] = active ? 'borrowed' : 'none';
    if (lease != null && active) {
      output['ownership'] = 'unconfirmed';
      if (fn['port'] != lease['port'] || lease['probe'] is! int)
        block('Unconfirmed lease; inspect the dedicated dashboard');
      final run = await dashboard.runOf(lease['probe']);
      if (run['id'] != lease['run'] || run['started'] != lease['started'])
        block('Runtime was replaced');
      output.addAll({'ownership': 'owned', 'runId': run['id']});
      if (lease['fingerprint'] != example.fingerprint && action != 'down')
        block('Stale source; stop the owned runtime before rebuilding');
    }
    if (action == 'status') return;
    if (action == 'down') {
      if (lease == null) {
        if (active) block('Refusing to stop a borrowed runtime');
        return;
      }
      if (active) {
        if (fn['status'] != 'running') block('Runtime is transitioning');
        await dashboard.api('stop', post: {});
        await dashboard.waitFor('stopped', lease['port']);
      }
      leases.release(lease);
      output['ownership'] = 'none';
      return;
    }
    if (action == 'invoke') {
      if (lease == null || fn['status'] != 'running')
        block('Invocation requires an owned running function');
      if (function != null && lease['ready'] != true) {
        block('Consumer readiness was not confirmed');
      }
      recheck();
      final trace = options.containsKey('--trace');
      final id = await dashboard.invoke(path, trace: trace);
      if ((trace || function != null) && id == lease['probe'])
        block('Dashboard reused the readiness probe');
      final run = await dashboard.runOf(
        id,
        tracedPath: trace || function != null ? path : null,
      );
      if (run['id'] != lease['run'] || run['started'] != lease['started'])
        block('Invocation ran on a different runtime');
      if (trace) output['archiveLink'] = 'execution-id';
      if (output['applicationPassed'] != true) exitCode = 1;
      return;
    }
    if (active || lease != null) block('Runtime already active or reserved');
    final int selected;
    if (port == null) {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      selected = socket.port;
      await socket.close();
    } else {
      selected = port;
    }
    final held = <String, Object>{
      'origin': origin,
      'workspace': dashboard.workspace,
      'id': example.id,
      'source': source,
      'port': selected,
      'fingerprint': example.fingerprint,
      if (device != null) 'device': digest(device),
    };
    recheck(starting: true);
    leases.reserve(held);
    output['ownership'] = 'pending';
    try {
      final start = await dashboard.api('start', post: {'port': selected});
      if (start['id'] != example.id || start['status'] != 'starting')
        throw RunnerFault('Unconfirmed startup');
      output['status'] = 'starting';
    } on FormatException {
      // A 409 means the runner did not accept this reservation.
      leases.release(held);
      output['ownership'] = 'none';
      rethrow;
    }
    try {
      await dashboard.waitFor('running', selected);
    } on RunnerFault {
      if (output['status'] == 'failed') {
        leases.release(held);
        output['ownership'] = 'none';
      }
      rethrow;
    }
    recheck();
    final id = await dashboard.probe(selected).timeout(dashboard.timeout);
    final run = await dashboard.runOf(
      id,
      tracedPath: function != null ? '/health' : null,
    );
    held.addAll({
      'probe': id,
      'run': run['id'],
      'started': run['started'],
      if (function != null) 'ready': output['applicationPassed'] == true,
    });
    leases.save();
    output.addAll({'ownership': 'owned', 'runId': run['id']});
    if (output['applicationPassed'] != true) exitCode = 1;
  } on TimeoutException {
    throw RunnerFault('Dashboard or readiness timeout');
  } on IOException {
    throw RunnerFault('Dashboard or runtime state unavailable');
  } finally {
    dashboard.client.close(force: true);
    leases.lock.closeSync();
    report.addAll(output);
  }
}
