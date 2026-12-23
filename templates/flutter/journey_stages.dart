// Optional consumer-side helper. Use once inside a single testWidgets callback.
import 'dart:async';

typedef JourneyCheck = FutureOr<void> Function();

/// Run ordered checks before the body. Always attempt every teardown check
/// after setup starts, even when a prerequisite, the body or cleanup fails.
/// Callbacks must throw on failure. Names are public labels, never user data.
Future<void> runJourney({
  Map<String, JourneyCheck> prerequisites = const {},
  required JourneyCheck body,
  Map<String, JourneyCheck> teardown = const {},
}) async {
  final before = Map<String, JourneyCheck>.of(prerequisites);
  final after = Map<String, JourneyCheck>.of(teardown);
  const expected = String.fromEnvironment('APPWEVAL_STAGES');
  final signature = '${before.keys.join(',')}:${after.keys.join(',')}';
  if (before.length > 16 ||
      after.length > 16 ||
      [
        ...before.keys,
        ...after.keys,
      ].any((name) => !RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(name)) ||
      expected.isNotEmpty && signature != expected) {
    throw StateError('Journey check names or order do not match');
  }

  Object? first;
  StackTrace? trace;
  Future<void> check(String stage, String name, JourneyCheck callback) async {
    try {
      await callback();
    } catch (error, stack) {
      first ??= error;
      trace ??= stack;
      print('APPWEVAL_STAGE_V1:$stage:$name:failed');
      return;
    }
    print('APPWEVAL_STAGE_V1:$stage:$name:passed');
  }

  try {
    for (final entry in before.entries) {
      await check('prerequisite', entry.key, entry.value);
      if (first != null) break;
    }
    if (first == null) await check('body', 'run', body);
  } finally {
    for (final entry in after.entries) {
      await check('teardown', entry.key, entry.value);
    }
  }
  if (first != null) Error.throwWithStackTrace(first!, trace!);
}
