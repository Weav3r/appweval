// Test support only. No SDK dependency, network client or live authorization.
import 'dart:async';

typedef JourneyClient = ({String endpoint, String project});
typedef JourneyBindings = ({
  JourneyClient account,
  JourneyClient database,
  String databaseId,
  ({JourneyClient client, String executionUrl})? function,
});
typedef JourneySession = ({String actor, String tenant});

class JourneyTargetFailure implements Exception {
  final String category;
  const JourneyTargetFailure._(this.category);
  @override
  String toString() => 'APPWEVAL_TARGET_V1:$category';
}

/// Compare reviewed expectations with live *consumer-side* settings. This
/// cannot attest to a deployment, grant permissions or validate a backend.
class JourneyTarget {
  final JourneyClient expected;
  final String databaseId;
  final String? functionId;
  final JourneySession session;
  final JourneyBindings Function() bindings;
  final Future<JourneySession?> Function() readSession;

  JourneyTarget({
    required this.expected,
    required this.databaseId,
    required this.session,
    required this.bindings,
    required this.readSession,
    this.functionId,
  }) {
    final url = Uri.tryParse(expected.endpoint);
    final id = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,35}$');
    if (url == null ||
        url.toString() != expected.endpoint ||
        !RegExp(
          r'^https://[a-z0-9.-]+(:[0-9]+)?/v1$',
        ).hasMatch(expected.endpoint) ||
        url.port < 1 ||
        url.port > 65535 ||
        [
          expected.project,
          databaseId,
          session.actor,
          session.tenant,
          ?functionId,
        ].any((v) => !id.hasMatch(v))) {
      throw const JourneyTargetFailure._('expectation');
    }
  }

  void _checkBindings() {
    final JourneyBindings current;
    try {
      current = bindings();
    } catch (_) {
      throw const JourneyTargetFailure._('bindings');
    }
    if (current.account != expected)
      throw const JourneyTargetFailure._('account-client');
    if (current.database != expected || current.databaseId != databaseId) {
      throw const JourneyTargetFailure._('database');
    }
    final route = current.function;
    if (functionId == null
        ? route != null
        : route == null ||
              route.client != expected ||
              route.executionUrl !=
                  '${expected.endpoint}/functions/$functionId/executions') {
      throw const JourneyTargetFailure._('function');
    }
  }

  /// Use as a prerequisite and repeat immediately before a write. Do not
  /// return cached user data or silently refresh a rejected session.
  Future<void> check() async {
    _checkBindings();
    final JourneySession? current;
    try {
      current = await readSession().timeout(const Duration(seconds: 10));
    } on TimeoutException {
      throw const JourneyTargetFailure._('timeout');
    } catch (_) {
      throw const JourneyTargetFailure._('session');
    }
    _checkBindings();
    if (current == null) throw const JourneyTargetFailure._('session');
    if (current.actor != session.actor)
      throw const JourneyTargetFailure._('actor');
    if (current.tenant != session.tenant)
      throw const JourneyTargetFailure._('tenant');
  }
}
