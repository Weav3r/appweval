// Copy into integration_test/. Linux appweval journeys only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _confirmed = 'APPWEVAL_READBACK_V1:confirmed\n';

/// Reader entry point. Only a completed, positive check emits confirmation.
Future<void> reportReadback(FutureOr<bool> Function() read) async {
  if (await read()) {
    stdout.write(_confirmed);
  } else {
    exitCode = 1;
  }
}

/// Run integration_test/readback/<name>.dart in a new Dart VM. No Flutter
/// state, callback arguments or caller environment are forwarded to the reader.
/// The process shares the disposable filesystem, not a separate trust boundary.
Future<void> expectReadback(
  String name, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final dart = Platform.environment['APPWEVAL_DART'];
  if (dart == null || !Platform.isLinux) {
    throw StateError('Readback requires an appweval Linux journey');
  }
  if (!RegExp(r'^[a-z][a-z0-9_]{0,31}$').hasMatch(name) ||
      timeout <= Duration.zero ||
      timeout > const Duration(minutes: 1)) {
    throw ArgumentError('Invalid readback name or timeout');
  }
  final expected = ascii.encode(_confirmed);
  final Process child;
  try {
    child = await Process.start(
      dart,
      ['--disable-dart-dev', 'integration_test/readback/$name.dart'],
      workingDirectory: '/work',
      includeParentEnvironment: false,
      environment: const {
        'HOME': '/tmp/home',
        'DART_SUPPRESS_ANALYTICS': 'true',
      },
    );
  } on ProcessException {
    throw StateError('Readback could not start');
  }
  // Compare on the fly. Never retain, print or forward reader diagnostics.
  var matched = 0;
  var rejected = false;
  void reject() {
    if (!rejected) child.kill(ProcessSignal.sigkill);
    rejected = true;
  }

  final output = child.stdout.forEach((chunk) {
    for (final byte in chunk) {
      if (matched >= expected.length || expected[matched] != byte) {
        reject();
        return;
      }
      matched++;
    }
  });
  final errors = child.stderr.forEach((_) => reject());
  try {
    await Future.wait([
      child.stdin.close(),
      output,
      errors,
      child.exitCode,
    ]).timeout(timeout);
  } on TimeoutException {
    child.kill(ProcessSignal.sigkill);
    await child.exitCode;
    throw StateError('Readback timed out');
  }
  if (rejected || await child.exitCode != 0 || matched != expected.length) {
    throw StateError('Readback not confirmed');
  }
}
