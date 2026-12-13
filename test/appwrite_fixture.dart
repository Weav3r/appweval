import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/fixtures.dart';

// Only test/appwrite_cli.sh mounts these executables and the empty CLI home.
void main(List<String> args) {
  if (Platform.resolvedExecutable != '/fixtures' ||
      Directory.current.path != '/work' ||
      Platform.environment['HOME'] != '/tmp/rows-home')
    exit(2);
  final report = <String, Object>{'liveAllowed': false};
  try {
    fixtureCommand(
      args,
      report,
      cli: (arguments) {
        final result = Process.runSync(
          '/usr/bin/timeout',
          [
            '-k',
            '1',
            '6',
            '/opt/node',
            '/opt/node_modules/appwrite-cli/run.js',
            ...arguments,
          ],
          workingDirectory: '/tmp/rows-work',
          includeParentEnvironment: false,
          environment: {
            'HOME': '/tmp/rows-home',
            'PATH': '/usr/bin',
            'APPWRITE_ENDPOINT': 'http://127.0.0.1:32721/v1',
            'APPWRITE_PROJECT_ID': 'fixture-test',
            'APPWRITE_NO_UPDATE_CHECK': '1',
          },
        );
        return (exit: result.exitCode, output: result.stdout as String);
      },
    );
  } on FormatException {
    exitCode = 2;
  }
  stdout.writeln(jsonEncode(report));
}
