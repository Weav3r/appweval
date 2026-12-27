import 'dart:convert';
import 'dart:io';
import 'discovery.dart';
import 'debug_session.dart';
import 'journey_diagnostics.dart';
import 'journey_poll.dart';
import 'journey_stages.dart';
import 'journey_target.dart';
import 'journey_trace.dart';
import 'synthetic_capture.dart';
import 'scoring.dart';
import 'target_policy.dart';

void check(bool ok, String label) {
  if (!ok) throw StateError(label);
}

Future<void> main(List<String> args) async {
  checkScoring();
  checkTargetPolicy();
  checkJourneyDiagnostics();
  await checkDebugSession();
  checkJourneyTrace();
  await checkJourneyPoll();
  final receipts = await Process.run(Platform.resolvedExecutable, [
    '--disable-dart-dev',
    '-DAPPWEVAL_TRACE_RUN=1000000000000000-123456789abc',
    Platform.script.resolve('journey_request.dart').toFilePath(),
  ]);
  check(
    receipts.exitCode == 0 && receipts.stdout == '' && receipts.stderr == '',
    'Request receipt controls',
  );
  checkSyntheticCapture();
  await checkJourneyStages();
  await checkJourneyTarget();
  final tmp = Directory.systemTemp.createTempSync('appweval-');
  try {
    final primary = '${tmp.path}/primary';
    final linked = '${tmp.path}/linked tree';
    void git(List<String> command) {
      final result = Process.runSync(
        '/usr/bin/git',
        command,
        workingDirectory: tmp.path,
        includeParentEnvironment: false,
        environment: {
          'HOME': tmp.path,
          'GIT_CONFIG_NOSYSTEM': '1',
          'PATH': '/usr/bin:/bin',
        },
      );
      check(result.exitCode == 0, 'fixture git: ${result.stderr}');
    }

    git(['init', '-q', '-b', 'main', primary]);
    void commit(String name) => git([
      '-C',
      primary,
      '-c',
      'user.name=Fixture',
      '-c',
      'user.email=test@example.invalid',
      'commit',
      '--allow-empty',
      '-qm',
      name,
    ]);
    commit('first');
    git(['-C', primary, 'worktree', 'add', '--detach', linked]);
    commit('second');
    final alias = Link('${tmp.path}/alias')..createSync(linked);
    final marker = File('$linked/untracked')..writeAsStringSync('untouched');
    final hook = File('${tmp.path}/monitor')
      ..writeAsStringSync('#!/bin/sh\ntouch "${tmp.path}/ran"\n');
    git(['-C', primary, 'config', 'core.fsmonitor', hook.path]);
    check(
      Process.runSync('chmod', ['700', hook.path]).exitCode == 0,
      'fixture permissions',
    );

    Future<Map> doctor(
      String path, {
      String profile = 'offline',
      int code = 2,
    }) async {
      final source = args.isEmpty;
      final result = await Process.run(
        source ? Platform.resolvedExecutable : args.single,
        [
          if (source) 'bin/appweval.dart',
          'doctor',
          '--json',
          '--worktree',
          path,
          '--profile',
          profile,
        ],
        environment: {'GIT_DIR': '$primary/.git', 'GIT_WORK_TREE': primary},
      );
      check(
        result.exitCode == code,
        'doctor expected $code: ${result.stdout} ${result.stderr}',
      );
      final data = jsonDecode(result.stdout) as Map;
      check(
        data['liveAllowed'] == false &&
            data['outcome'] == (code == 0 ? 'passed' : 'blocked'),
        'offline result',
      );
      return data;
    }

    final first = await doctor(primary);
    final second = await doctor(alias.path);
    check(
      second['reason'].startsWith('Missing .appweval') &&
          second['branch'] == 'HEAD' &&
          second['root'] == Directory(linked).resolveSymbolicLinksSync() &&
          first['revision'] != second['revision'],
      'wrong checkout',
    );
    await doctor(linked, profile: 'dev', code: 2);
    await checkDiscovery(tmp.path, primary, linked, args);
    await doctor(tmp.path, code: 2);
    final broken = Directory('${tmp.path}/broken')..createSync();
    File('${broken.path}/.git').writeAsStringSync('gitdir: ../absent\n');
    await doctor(broken.path, code: 2);
    check(
      !File('${tmp.path}/ran').existsSync() &&
          marker.readAsStringSync() == 'untouched',
      'unsafe discovery',
    );
    await checkFakes(linked);
    stdout.writeln(
      'PASS: target policy, worktrees, config, SDK checks, offline refusals, fake appwlocal and Appwrite',
    );
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

// Only the fields needed for workspace selection and an account lookup.
Future<void> checkFakes(String path) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    final workspace = {'id': '1', 'project': path};
    server.listen((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (request.method != 'GET') {
        response.statusCode = 405;
      } else if (request.uri.path == '/api/state') {
        response.write(
          jsonEncode({
            'workspaces': [workspace],
            'workspace': request.uri.queryParameters['workspace'] == '1'
                ? {
                    ...workspace,
                    'projectId': 'synthetic',
                    'functions': [
                      {'id': 'demo', 'status': 'stopped'},
                    ],
                  }
                : null,
          }),
        );
      } else if (request.uri.path == '/v1/account' &&
          request.headers.value('x-appwrite-project') == 'synthetic') {
        response.write(jsonEncode({r'$id': 'actor'}));
      } else {
        response.statusCode = 403;
        response.write(
          jsonEncode({'code': 403, 'type': 'general_unauthorized_scope'}),
        );
      }
      await response.close();
    });
    Future<Map> get(String route, {String? project, int code = 200}) async {
      final req = await client.get(server.address.address, server.port, route);
      if (project != null) req.headers.set('x-appwrite-project', project);
      final res = await req.close();
      check(res.statusCode == code, 'fake status');
      return jsonDecode(await utf8.decoder.bind(res).join()) as Map;
    }

    final state = await get('/api/state');
    check(
      state['workspace'] == null &&
          state['workspaces'].single['project'] == path,
      'list',
    );
    final selected = (await get('/api/state?workspace=1'))['workspace'];
    check(selected['functions'].single['status'] == 'stopped', 'detail');
    final actor = await get('/v1/account', project: selected['projectId']);
    check(actor[r'$id'] == 'actor', 'account');
    await get('/v1/account', project: 'wrong', code: 403);
  } finally {
    client.close(force: true);
    await server.close(force: true);
  }
}
