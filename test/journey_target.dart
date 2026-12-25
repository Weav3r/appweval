import 'dart:async';
import '../templates/flutter/journey_target.dart';

Future<void> checkJourneyTarget() async {
  const client = (endpoint: 'https://test.example.invalid/v1', project: 'demo');
  const other = (endpoint: 'https://test.example.invalid/v1', project: 'other');
  const moved = (endpoint: 'https://other.example.invalid/v1', project: 'demo');
  const route = 'https://test.example.invalid/v1/functions/send/executions';
  const session = (actor: 'member', tenant: 'workspace');
  var account = client, database = client, function = client;
  var db = 'records', url = route;
  var withFunction = true, broken = false;
  var reads = 0;
  Future<JourneySession?> Function() observe = () async => session;
  JourneyTarget target({
    JourneyClient expected = client,
    String? id = 'send',
  }) => JourneyTarget(
    expected: expected,
    databaseId: 'records',
    functionId: id,
    session: session,
    bindings: () {
      if (broken) throw StateError('private');
      return (
        account: account,
        database: database,
        databaseId: db,
        function: withFunction ? (client: function, executionUrl: url) : null,
      );
    },
    readSession: () {
      reads++;
      return observe();
    },
  );
  final guard = target();
  Future<void> refuse(
    String category, {
    bool read = false,
    JourneyTarget Function()? create,
  }) async {
    final before = reads;
    try {
      await (create?.call() ?? guard).check();
    } on JourneyTargetFailure catch (error) {
      if (error.toString() == 'APPWEVAL_TARGET_V1:$category' &&
          reads == before + (read ? 1 : 0))
        return;
    }
    throw StateError('Incorrect pre-action refusal: $category');
  }

  await guard.check();
  if (reads != 1) throw StateError('Missing first session read');
  for (final endpoint in [
    'http://test.example.invalid/v1',
    'https://test.example.invalid/api/state',
    'https://test.example.invalid/v1?private',
  ]) {
    await refuse(
      'expectation',
      create: () => target(expected: (endpoint: endpoint, project: 'demo')),
    );
  }
  broken = true;
  await refuse('bindings');
  broken = false;
  for (final mismatch in [other, moved]) {
    account = mismatch;
    await refuse('account-client');
    account = client;
    database = mismatch;
    await refuse('database');
    database = client;
    function = mismatch;
    await refuse('function');
    function = client;
  }
  db = 'other';
  await refuse('database');
  db = 'records';
  for (final wrong in [
    '$route?private',
    'http://127.0.0.1:1234/api/state',
    route.replaceFirst('/send/', '/other/'),
  ]) {
    url = wrong;
    await refuse('function');
  }
  url = route;
  await refuse('function', create: () => target(id: null));
  withFunction = false;
  await refuse('function');
  await target(id: null).check();
  withFunction = true;
  observe = () async => null;
  await refuse('session', read: true);
  observe = () async => throw StateError('private');
  await refuse('session', read: true);
  observe = () async => throw TimeoutException('private');
  await refuse('timeout', read: true);
  observe = () async => (actor: 'other', tenant: 'workspace');
  await refuse('actor', read: true);
  observe = () async => (actor: 'member', tenant: 'other');
  await refuse('tenant', read: true);
  observe = () async {
    await Future<void>.value();
    database = moved;
    return session;
  };
  await refuse('database', read: true);
  database = client;
  observe = () async => session;
  final before = reads;
  await guard.check();
  if (reads != before + 1) throw StateError('Session was not rechecked');
}
