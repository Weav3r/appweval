import 'dart:async';
import 'dart:convert';
import 'dart:io';

// Compare direct child cancellation in the VM and compiled executable.
Future<void> main() async {
  final child = await Process.start('/usr/bin/sleep', [
    '30',
  ], includeParentEnvironment: false);
  try {
    final sent = child.kill(ProcessSignal.sigterm);
    final code = await child.exitCode.timeout(const Duration(seconds: 3));
    if (!sent || code != -ProcessSignal.sigterm.signalNumber) {
      throw StateError('Unexpected child exit: $code');
    }
    stdout.writeln(jsonEncode({'childExit': code}));
  } on TimeoutException {
    child.kill(ProcessSignal.sigkill);
    rethrow;
  }
}
