import 'dart:async';
import 'dart:convert';

// One owned `flutter run --machine` process. Never pass through daemon JSON,
// VM service URIs, app logs, target names or arbitrary extension methods.
class DebugSession {
  final Stream<List<int>> input;
  final void Function(String) send, notify, stop;
  DebugSession(this.input, this.send, this.notify, this.stop);

  static final _action = RegExp(
    r'^(inspect|tap|route|semantics|fill|boundary) ([a-z][a-z0-9_-]{0,31})$',
  );
  static const _targetErrors = {'missing', 'ambiguous', 'refused', 'exception'};
  static const _states = {
    'status': {
      'ready',
      'layout-overflow',
      'framework-error',
      'root-isolate-error',
    },
    'inspect': {..._targetErrors, 'not-hittable', 'hittable'},
    'tap': {..._targetErrors, 'not-hittable', 'tapped'},
    'route': {..._targetErrors, 'current', 'inactive', 'no-route'},
    'semantics': {
      ..._targetErrors,
      'editable',
      'button',
      'other',
      'obscured',
      'read-only',
    },
    'fill': {..._targetErrors, 'not-hittable', 'accepted', 'rejected'},
    'boundary': {'eligible', 'refused', 'exception'},
  };
  final _steps = <Map<String, String>>[];
  StreamSubscription<String>? _commands;
  String? _app, _pending;
  int _sequence = 0;
  bool _detached = false;

  void _request(String action, [String? target]) {
    _commands?.pause();
    _pending = action;
    final method = switch (action) {
      'detach' => 'app.stop',
      'reload' => 'app.restart',
      _ => 'app.callServiceExtension',
    };
    send(
      jsonEncode([
        {
          'id': ++_sequence,
          'method': method,
          'params': {
            'appId': _app,
            if (action == 'reload') 'fullRestart': false,
            if (method == 'app.callServiceExtension') ...{
              'methodName': 'ext.appweval.control',
              'params': {
                'action': action,
                if (target != null) 'target': target,
              },
            },
          },
        },
      ]),
    );
  }

  void _command(String line) {
    if (_steps.length >= 64 && line != 'detach') {
      stop('Debug command limit reached');
      return;
    }
    if (const {'status', 'reload', 'detach'}.contains(line)) {
      _request(line);
      return;
    }
    final match = _action.firstMatch(line);
    if (match == null) {
      _record('command', 'refused');
    } else {
      _request(match[1]!, match[2]);
    }
  }

  void _record(String action, String state) {
    _steps.add({'action': action, 'state': state});
    notify('debug: $action $state');
  }

  void line(String text) {
    if (!text.startsWith('[{') || _detached) return;
    final Object? packet;
    try {
      packet = jsonDecode(text);
    } on FormatException {
      return;
    }
    if (packet is! List || packet.length != 1 || packet.first is! Map) return;
    final event = packet.first as Map;
    final params = event['params'];
    if (event['event'] == 'app.start') {
      if (_app != null ||
          params is! Map ||
          params['mode'] != 'debug' ||
          params['appId'] is! String ||
          !RegExp(r'^[a-zA-Z0-9_-]{1,80}$').hasMatch(params['appId'])) {
        stop('Unexpected debug launch');
        return;
      }
      _app = params['appId'];
      return;
    }
    if (event['event'] == 'app.started' &&
        _sequence == 0 &&
        _app != null &&
        params is Map &&
        params['appId'] == _app) {
      _request('status');
      return;
    }
    final action = _pending;
    if (action == null || event['id'] is! int || event['id'] != _sequence)
      return;
    _pending = null;
    final result = event.containsKey('error') ? null : event['result'];
    if (action == 'detach') {
      if (result != true) {
        stop('Debug stop not confirmed');
        return;
      }
      _detached = true;
      _record(action, 'stopped');
      return;
    }
    if (action == 'reload') {
      _record(
        action,
        result is Map && result['code'] == 0 ? 'accepted' : 'failed',
      );
    } else {
      final state = result is Map ? result['state'] : null;
      if (state is! String || !_states[action]!.contains(state)) {
        stop('Debug extension unavailable or invalid');
        return;
      }
      _record(action, state);
    }
    if (_commands == null) {
      notify(
        'debug: inspect NAME | route NAME | semantics NAME | fill NAME | boundary NAME | tap NAME | status | reload | detach',
      );
      var bytes = 0;
      _commands = input
          .map((chunk) {
            bytes += chunk.length;
            if (bytes > 8192) throw const FormatException();
            return chunk;
          })
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            _command,
            onDone: () => _request('detach'),
            onError: (Object _) => stop('Invalid debug input'),
            cancelOnError: true,
          );
    } else {
      _commands!.resume();
    }
  }

  Future<void> close() async => _commands?.cancel();

  Map<String, Object> result(int code, String? stopped) {
    final clean = _detached && code == 0 && stopped == null;
    return {
      'outcome': clean
          ? 'detached'
          : stopped == 'cancelled'
          ? 'cancelled'
          : 'error',
      'exitCode': code,
      'debugSteps': _steps,
      if (!clean) 'reason': stopped ?? 'Debug session ended unexpectedly',
    };
  }
}
