import 'dart:async';
import 'dart:convert';
import 'package:appweval/src/debug_session.dart';

Future<void> checkDebugSession() async {
  const start =
      '[{"event":"app.start","params":{"appId":"synthetic","mode":"debug"}}]';
  const ready = '[{"event":"app.started","params":{"appId":"synthetic"}}]';
  const ok = '[{"id":1,"result":{"state":"ready"}}]';
  for (final eof in [false, true]) {
    final input = StreamController<List<int>>();
    final calls = <String>[];
    final output = <String>[];
    final stopped = Completer<void>();
    late DebugSession session;
    void send(String line) {
      final packet = jsonDecode(line).single as Map;
      final params = packet['params'] as Map;
      final method = packet['method'];
      if (params['appId'] != 'synthetic')
        throw StateError('Unowned app selected');
      Object reply;
      if (method == 'app.callServiceExtension') {
        if (params['methodName'] != 'ext.appweval.control')
          throw StateError('Unexpected extension');
        final action = params['params']['action'];
        calls.add(action);
        if (action == 'fill' &&
            jsonEncode(params['params']) !=
                '{"action":"fill","target":"private"}') {
          throw StateError('Unexpected input payload');
        }
        reply = {
          'state': switch (action) {
            'status' => 'ready',
            'tap' => 'tapped',
            'inspect' => 'missing',
            'route' => 'current',
            'semantics' => 'editable',
            'fill' => 'accepted',
            'boundary' => 'refused',
            _ => throw StateError('Unexpected action'),
          },
        };
      } else if (method == 'app.restart' && params['fullRestart'] == false) {
        calls.add('reload');
        reply = {'code': 1, 'message': 'private'};
      } else if (method == 'app.stop') {
        calls.add('stop');
        reply = true;
      } else {
        throw StateError('Unexpected daemon method');
      }
      scheduleMicrotask(() {
        session.line(
          jsonEncode([
            {'id': packet['id'], 'result': reply},
          ]),
        );
        if (method == 'app.stop') stopped.complete();
      });
    }

    session = DebugSession(
      input.stream,
      send,
      output.add,
      (reason) => stopped.completeError(StateError(reason)),
    );
    session.line(start);
    session.line('[{"event":"app.debugPort","params":{"wsUri":"private"}}]');
    session.line('[{"event":"app.log","params":{"log":"private"}}]');
    session.line(ready.replaceFirst('synthetic', 'other'));
    if (calls.isNotEmpty) throw StateError('Foreign app started');
    session.line(ready);
    input.add(
      utf8.encode(
        'inspect private\napp.stop\nroute private\nsemantics private\n'
        'fill private secret\nfill private\nboundary private\n'
        'tap private\nreload\n${eof ? '' : 'detach\ntap after\n'}',
      ),
    );
    unawaited(input.close());
    await stopped.future.timeout(const Duration(seconds: 2));
    await session.close();
    final result = session.result(0, null);
    if (calls.join(',') !=
            'status,inspect,route,semantics,fill,boundary,tap,reload,stop' ||
        result['outcome'] != 'detached' ||
        output.where((line) => line == 'debug: command refused').length != 2 ||
        !output.contains('debug: fill accepted') ||
        !output.contains('debug: boundary refused') ||
        !output.contains('debug: reload failed') ||
        jsonEncode([output, result]).contains(RegExp('private|secret')) ||
        session.result(0, 'timeout')['outcome'] != 'error') {
      throw StateError('Unsafe debug session result');
    }
  }
  for (final response in [start, ok.replaceFirst('ready', 'private')]) {
    final errors = <String>[];
    final session = DebugSession(
      const Stream.empty(),
      (_) {},
      (_) {},
      errors.add,
    );
    session
      ..line(start)
      ..line(ready)
      ..line(response);
    if (errors.length != 1 ||
        errors.single.contains('private') ||
        session.result(0, null)['outcome'] != 'error') {
      throw StateError('Invalid debug state accepted');
    }
    await session.close();
  }
}
