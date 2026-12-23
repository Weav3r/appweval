// Optional consumer-side helper. Use once inside a single testWidgets callback.
import 'dart:async';

typedef JourneyCheck = FutureOr<void> Function();

/// Run ordered checks before the body. Always attempt every teardown check
/// after setup starts, even when a prerequisite, the body or cleanup fails.
/// Callbacks must throw on failure. Names are public labels, never user data.
Future<void> runJourney({
  Map<String, JourneyCheck> prerequisites = const {},
  required JourneyCheck body,
  Map<String, JourneyCheck> assertions = const {},
  Map<String, JourneyCheck> teardown = const {},
}) async {
  final before = Map<String, JourneyCheck>.of(prerequisites);
  final checks = Map<String, JourneyCheck>.of(assertions);
  final after = Map<String, JourneyCheck>.of(teardown);
  const expected = String.fromEnvironment('APPWEVAL_STAGES');
  final groups = [before, if (checks.isNotEmpty) checks, after];
  final signature = groups.map((group) => group.keys.join(',')).join(':');
  final label = RegExp(r'^[a-z][a-z0-9_-]{0,31}$');
  if (groups.any(
        (group) =>
            group.length > 16 ||
            group.keys.any((name) => !label.hasMatch(name)),
      ) ||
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
    for (final entry in checks.entries) {
      if (first != null) break;
      await check('assertion', entry.key, entry.value);
    }
  } finally {
    for (final entry in after.entries) {
      await check('teardown', entry.key, entry.value);
    }
  }
  if (first != null) Error.throwWithStackTrace(first!, trace!);
}
