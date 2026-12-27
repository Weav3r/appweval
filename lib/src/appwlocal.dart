import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'config.dart';
import 'evidence.dart';

// Both pinned examples and explicitly approved local sources use the same
// dashboard lifecycle. Consumer routes are GET-only, never example payloads.
class RuntimeFunction {
  final String root, id, path, runtime, entrypoint, fingerprint;
  final bool smoke;
  final String? route;
  final int seconds;
  RuntimeFunction(
    this.root,
    this.id,
    this.path,
    this.runtime,
    this.entrypoint,
    this.fingerprint,
    this.smoke, {
    this.route,
    this.seconds = 15,
  });

  factory RuntimeFunction.example(String directory, {required bool starting}) {
    final root = Directory(directory).resolveSymbolicLinksSync();
    final config = readSmall(local(root, 'appwrite.config.json'));
    final data = fields(jsonDecode(config), {'functions'});
    final functions = data['functions'];
    if (functions is! List || functions.length != 1)
      block('Expected one synthetic function');
    final fn = fields(functions.single, {
      r'$id',
      'name',
      'runtime',
      'path',
      'entrypoint',
      'timeout',
    });
    final id = fn[r'$id'];
    if (id is! String ||
        !(id == 'appwlocal-smoke-example' ||
            RegExp(r'^appweval-[a-f0-9]{16}$').hasMatch(id)))
      block('Expected an isolated example ID');
    final smoke = fn['runtime'] == 'go-1.23';
    final runtime = smoke ? 'go-1.23' : 'dart-3.11';
    final path = smoke ? 'hello' : 'backend';
    final visibility = !smoke && fn['entrypoint'] == 'lib/read_probe.dart';
    final entrypoint = smoke
        ? 'main.go'
        : visibility
        ? 'lib/read_probe.dart'
        : 'lib/main.dart';
    if (fn['runtime'] != runtime ||
        fn['path'] != path ||
        fn['entrypoint'] != entrypoint ||
        fn['timeout'] != 15)
      block('Unrecognized example runtime or entrypoint');
    final source = local(root, path);
    for (final item in Directory(root).listSync(followLinks: false)) {
      if (item.path != source && item.path != '$root/appwrite.config.json')
        block('Use a dedicated example directory');
    }
    final hashes = <List<String>>[];
    final files = Directory(source).listSync(
      recursive: true,
      followLinks: false,
    )..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final name = file.path.substring(source.length + 1);
      if (file is Link) block('Linked runtime input');
      if (name == '.appwrite' || name.startsWith('.appwrite/')) {
        if (starting)
          block('Use a fresh workspace without runner scratch files');
        continue;
      }
      if (file is Directory) continue;
      if (file is! File ||
          !RegExp(
            r'^(main\.go|go\.mod|lib/(main|tasks|worker|read_probe|visibility)\.dart|pubspec\.(yaml|lock))$',
          ).hasMatch(name) ||
          file.lengthSync() > 65536)
        block('Unexpected runtime input');
      hashes.add([name, sha256.convert(file.readAsBytesSync()).toString()]);
    }
    final hash = digest(jsonEncode(hashes));
    final expected = smoke
        ? '43fd48447a32ef34145fb9ebfb87bd9fb130ce7a5fc5c745c6c91974fdfdccc3'
        : visibility
        ? '12f71bfa9f215f356e045c94f036fd72c05744c591a90c75732445b1cbf68c00'
        : '0e9a9d83736bd0756796941cd57df8f437177c8a3d32790da5791303e968dbd3';
    if (hash != expected) block('Example source or dependencies have changed');
    return RuntimeFunction(
      root,
      id,
      path,
      runtime,
      entrypoint,
      digest('$config:$hash'),
      smoke,
    );
  }
}

class RunnerFault implements Exception {
  final String message;
  RunnerFault(this.message);
}

class DashboardApi {
  final String origin;
  final Duration timeout;
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  final output = <String, Object>{};
  late String workspace;
  DashboardApi(this.origin, this.timeout) {
    final uri = Uri.tryParse(origin);
    if (uri == null ||
        !RegExp(r'^http://127\.0\.0\.1:[1-9][0-9]{0,4}$').hasMatch(origin) ||
        uri.port > 65535 ||
        uri.origin != origin)
      block('Use an exact dedicated IPv4 loopback HTTP origin');
  }

  Future<Map> api(String route, {Map? post}) async {
    Future<Map> send() async {
      final request = await client.openUrl(
        post == null ? 'GET' : 'POST',
        Uri.parse('$origin/api/$route'),
      );
      request.followRedirects = false;
      if (post != null) {
        request.headers.set('Origin', origin);
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(post));
      }
      final response = await request.close();
      final bytes = <int>[];
      await for (final part in response) {
        if (bytes.length + part.length > 512 * 1024)
          throw RunnerFault('Oversized dashboard response');
        bytes.addAll(part);
      }
      final status = response.statusCode;
      Object? value;
      try {
        value = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        // Never include dashboard response text in diagnostics.
      }
      if (route == 'invoke') {
        output['transportStatus'] = status;
        // appwlocal can archive an invocation even when the runtime drops it.
        final id = value is Map ? value['executionId'] : null;
        if (id is int && id > 0) output['executionId'] = id;
      }
      if (status == 409) block('Dashboard resource busy');
      if (status != (route == 'start' || route == 'stop' ? 202 : 200)) {
        output['transportStatus'] = status;
        throw RunnerFault('Dashboard rejected request');
      }
      if (value is! Map) throw RunnerFault('Invalid dashboard response');
      return value;
    }

    return send().timeout(timeout);
  }

  Future<Map> workspaceState(String root, {String? function}) async {
    final overview = await api('state');
    final list = overview['workspaces'];
    if (list is! List ||
        list.length != 1 ||
        list.single is! Map ||
        list.single['project'] != root ||
        list.single['error'] != null)
      block('Expected one exact, dedicated workspace');
    final key = list.single['id'];
    if (key is! String || !RegExp(r'^[1-9][0-9]*$').hasMatch(key))
      block('Invalid workspace ID');
    if (output.containsKey('workspace') && key != workspace)
      block('Dashboard workspace changed');
    workspace = key;
    output['workspace'] = key;
    final focus = function == null ? '' : '&function=$function';
    final detail = (await api('state?workspace=$key$focus'))['workspace'];
    if (detail is! Map ||
        detail['id'] != key ||
        detail['project'] != root ||
        detail['error'] != null) {
      block('Unexpected dashboard target');
    }
    return detail;
  }
}

class Dashboard extends DashboardApi {
  final RuntimeFunction example;
  Dashboard(String origin, this.example, Duration timeout)
    : super(origin, timeout);

  @override
  Future<Map> api(String route, {Map? post}) => super.api(
    route,
    post: post == null
        ? null
        : {'workspace': workspace, 'id': example.id, ...post},
  );

  Future<Map> state() async {
    final detail = await workspaceState(example.root, function: example.id);
    if (detail['projectId'] != null) block('Unexpected dashboard target');
    final functions = detail['functions'];
    if (functions is! List ||
        (example.route == null && functions.length != 1) ||
        functions.any((f) => f is! Map))
      block('Ambiguous dashboard function');
    final matches = functions.where((f) => f['id'] == example.id).toList();
    if (matches.length != 1) block('Ambiguous dashboard function');
    final fn = matches.single as Map;
    if (appwriteRelative(fn['path']) != example.path ||
        fn['runtime'] != example.runtime ||
        fn['timeout'] != example.seconds ||
        (fn['entrypoint'] != null &&
            appwriteRelative(fn['entrypoint']) != example.entrypoint))
      block('Function identity mismatch');
    if (fn['prebuilt'] != false)
      block('Prebuilt bundle freshness is unverified');
    if (fn['repeat'] != null || fn['invoking'] != false)
      block('Function is busy');
    if (![
      'starting',
      'running',
      'stopping',
      'stopped',
      'failed',
    ].contains(fn['status']))
      block('Unknown runtime status');
    output['status'] = fn['status'];
    if (fn['port'] is int) output['port'] = fn['port'];
    return fn;
  }

  Future<void> waitFor(String target, int port) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < timeout) {
      final fn = await state().timeout(timeout - watch.elapsed);
      if (fn['status'] == 'failed') throw RunnerFault('Accepted action failed');
      if (fn['port'] != null && fn['port'] != port)
        block('Runtime port changed');
      if (fn['status'] == target && (target == 'stopped' || fn['port'] == port))
        return;
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    throw TimeoutException('Runtime readiness');
  }

  // Docker can accept TCP before the handler has started. Only retry the
  // read-only startup probe, never an explicit invocation or a function 500.
  Future<int> probe(int port) async {
    final attempts = <int>[];
    for (var attempt = 0; ; attempt++) {
      try {
        return await invoke(example.smoke ? '/' : '/health');
      } on RunnerFault {
        if (output['transportStatus'] != 502 || attempt >= 3) rethrow;
        final id = output['executionId'];
        if (id is int) {
          attempts.add(id);
          output['retryProbeIds'] = attempts;
        }
        await Future<void>.delayed(Duration(milliseconds: 200 << attempt));
        final fn = await state();
        if (fn['status'] != 'running' || fn['port'] != port) {
          block('Runtime changed during readiness probe');
        }
        output.remove('executionId');
        output.remove('transportStatus');
      }
    }
  }

  Future<int> invoke(String path, {bool trace = false}) async {
    final task = example.route == null && path == '/check';
    // Never accept a caller-selected ID or reuse one from a Flutter journey.
    String? token;
    if (trace) {
      final random = Random.secure();
      token =
          'aw-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
      output['requestId'] = token;
    }
    final result = await api(
      'invoke',
      post: {
        'method': task ? 'POST' : 'GET',
        'path': path,
        if (trace) 'headers': 'x-request-id: $token',
        if (task) 'body': jsonEncode({'title': 'Review'}),
      },
    );
    final id = result['executionId'];
    final status = result['status'];
    if (id is! int || id < 1 || status is! int)
      throw RunnerFault('Incomplete execution metadata');
    output.addAll({'executionId': id, 'functionStatus': status});
    if (result['truncated'] != false || result['body'] is! String)
      throw RunnerFault('Incomplete function response');
    final body = result['body'] as String;
    Object? json;
    try {
      json = jsonDecode(body);
    } on FormatException {
      /* health can be text */
    }
    if (trace) {
      output['requestEcho'] = json is Map && json['requestId'] == token
          ? 'matched'
          : 'unverified';
    }
    final valid = example.route != null
        ? body == 'ok' || json is Map && json['ok'] == true
        : path == '/health'
        ? body == 'ok'
        : json is Map &&
              (task
                  ? json['synthetic'] == true &&
                        json['clean'] == true &&
                        json['receipts'] == 1
                  : json['ok'] == true);
    output['applicationPassed'] = status == 200 && valid;
    return id;
  }

  Future<Map> runOf(int executionId, {String? tracedPath}) async {
    final detail = await api('execution?id=$executionId');
    final run = detail['run'];
    final execution = detail['execution'];
    if (run is! Map ||
        execution is! Map ||
        execution['id'] != executionId ||
        execution['run'] != run['id'] ||
        execution['function'] != example.id ||
        execution['workspace']?.toString() != workspace ||
        run['id'] is! int ||
        run['started'] is! int ||
        run['function'] != example.id ||
        run['workspace']?.toString() != workspace ||
        run['ended'] != null ||
        run['status'] != 'running')
      block('Cannot confirm active dashboard run');
    if (tracedPath != null) {
      final sequence = execution['function_sequence'];
      if (execution['trigger'] != 'manual' ||
          execution['path'] != tracedPath ||
          execution['method'] !=
              (example.route == null && tracedPath == '/check'
                  ? 'POST'
                  : 'GET') ||
          execution['status'] is! int ||
          execution['status'] != output['functionStatus'] ||
          execution['error'] != null ||
          sequence is! int ||
          sequence < 1 ||
          execution['duration'] is! int ||
          execution['duration'] < 0) {
        block('Dashboard execution metadata mismatch');
      }
      output['functionSequence'] = sequence;
    }
    return run;
  }
}
