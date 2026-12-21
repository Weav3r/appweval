import 'dart:convert';
import 'dart:io';
import 'fixture_resources.dart';
import 'package:appweval/src/fixtures.dart';
import 'package:appweval/src/target_policy.dart';

// Only test/appwrite_cli.sh mounts these executables and the empty CLI home.
void main(List<String> args) {
  if (Platform.resolvedExecutable != '/fixtures' ||
      Directory.current.path != '/work' ||
      Platform.environment['HOME'] != '/tmp/rows-home')
    exit(2);
  final report = <String, Object>{
    'liveAllowed': false,
    'profile': 'offline-appwrite-cli',
  };
  try {
    final link = ProjectLink.validate(
      '/work',
      'appwrite/dev.config.json',
      'fixture-test',
      'http://127.0.0.1:32721/v1',
    );
    final secondLink = ProjectLink.validate(
      '/work',
      'appwrite/second.config.json',
      'fixture-second-test',
      'http://127.0.0.1:32721/v1',
    );
    // Only this sandbox executable accepts process interruption points.
    final stop = Platform.environment['FIXTURE_TEST_STOP'];
    var membershipCreated = false;
    var created = false;
    var deleted = false;
    ({int exit, String output}) invoke(
      List<String> arguments,
      ProjectLink selectedLink,
    ) {
      if (arguments.first == 'whoami' &&
          (stop == 'ready' && created ||
              stop == 'checking' && deleted ||
              stop == 'partial' && membershipCreated)) {
        exit(77);
      }
      final result = Process.runSync(
        '/usr/bin/timeout',
        [
          '-k',
          '1',
          '6',
          '/opt/node',
          '/opt/node_modules/appwrite-cli/run.js',
          ...selectedLink.arguments(arguments),
        ],
        workingDirectory: '/tmp/rows-work',
        includeParentEnvironment: false,
        environment: {
          'HOME': '/tmp/rows-home',
          'PATH': '/usr/bin',
          'APPWRITE_NO_UPDATE_CHECK': '1',
        },
      );
      if (stop == 'revoked' &&
          arguments.first == 'users' &&
          arguments[1] == 'delete-session' &&
          result.exitCode == 0) {
        exit(77);
      }
      if (arguments.first == 'teams' &&
          arguments[1] == 'create-membership' &&
          result.exitCode == 0) {
        membershipCreated = true;
        if (stop == 'unconfirmed') exit(77);
      }
      if (arguments.first == 'tablesdb' && result.exitCode == 0) {
        if (arguments[1] == 'update-row' && stop == 'fenced') exit(77);
        if (arguments[1] == 'create-row') created = true;
        if (arguments[1] == 'delete-row') {
          deleted = true;
          if (stop == 'deleted') exit(77);
        }
      }
      return (exit: result.exitCode, output: result.stdout as String);
    }

    if (args.firstOrNull == 'multi') {
      final resources = LoopbackResources(
        (arguments) => invoke(arguments, link),
      );
      fixtureCommand(args.sublist(1), report, resources: resources);
      if (report['dryRun'] == true && report.containsKey('cleanupOrder')) {
        report['wouldRevokeSession'] = resources.wouldRevokeSession;
      }
    } else if (args.firstOrNull == 'identity-second') {
      checkCliIdentity(
        (arguments) => invoke(arguments, secondLink),
        endpoint: 'http://127.0.0.1:32721/v1',
        actor: 'fixture-operator',
        project: 'fixture-second-test',
        organization: 'fixture-second-org',
      );
      report['identity'] = 'verified second test peer';
    } else {
      fixtureCommand(args, report, cli: (arguments) => invoke(arguments, link));
    }
  } on FormatException {
    exitCode = 2;
  }
  stdout.writeln(jsonEncode(report));
}
