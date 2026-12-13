// Operator-only, compiled separately. Do not include the destination or policy
// fingerprint in normal CLI reports. No paths, aliases or endpoints as input.
import 'dart:convert';
import 'dart:io';
import 'package:appweval/src/target_policy.dart';

void main(List<String> args) {
  try {
    if (args.isNotEmpty) throw const FormatException();
    final target = checkMachineTodo();
    stdout.writeln(jsonEncode({'host': target.host, 'digest': target.digest}));
  } catch (_) {
    exitCode = 2;
  }
}
