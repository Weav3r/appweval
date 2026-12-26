import 'config.dart';

// These are consumer test results, never operator authorization or backend proof.
class JourneyEvidence {
  final Map<String, String> prerequisites;
  final Map<String, String> assertions;
  final Map<String, String> teardown;
  String _body = 'not-reported';
  int? _test;
  bool get started => _test != null;
  bool _finished = false, _invalid = false;

  JourneyEvidence(JourneySpec spec)
    : prerequisites = {
        for (final key in spec.prerequisites) key: 'not-reported',
      },
      assertions = {for (final key in spec.assertions) key: 'not-reported'},
      teardown = {for (final key in spec.teardown) key: 'not-reported'};

  static const _prefix = 'APPWEVAL_STAGE_V1:';
  static bool _done(Map<String, String> items) =>
      !items.containsValue('not-reported');

  void event(Map event, {void Function(int, String, String, String)? record}) {
    final id = event['testID'];
    if (id is! int) return;
    if (event['type'] == 'testDone' && id == _test) {
      _finished = true;
      if (event['hidden'] != false || event['skipped'] == true) _invalid = true;
      return;
    }
    final text = event['message'];
    if (event['type'] != 'print' ||
        text is! String ||
        !text.startsWith(_prefix))
      return;
    _test ??= id;
    if (text.length > 100) {
      _invalid = true;
      return;
    }
    final parts = text.substring(_prefix.length).split(':');
    if (id != _test ||
        _finished ||
        parts.length != 3 ||
        !const {'passed', 'failed'}.contains(parts.last)) {
      _invalid = true;
      return;
    }
    final [phase, key, status] = parts;
    final blocked = prerequisites.containsValue('failed');
    if (phase == 'prerequisite' && !blocked && !_done(prerequisites)) {
      _record(prerequisites, key, status);
    } else if (phase == 'body' &&
        key == 'run' &&
        _body == 'not-reported' &&
        !blocked &&
        _done(prerequisites)) {
      _body = status;
    } else if (phase == 'assertion' &&
        _body == 'passed' &&
        !assertions.containsValue('failed')) {
      _record(assertions, key, status);
    } else if (phase == 'teardown' &&
        (blocked ||
            _body == 'failed' ||
            _body == 'passed' &&
                (_done(assertions) || assertions.containsValue('failed')))) {
      _record(teardown, key, status);
    } else {
      _invalid = true;
    }
    if (!_invalid) record?.call(id, phase, key, status);
  }

  void _record(Map<String, String> items, String key, String status) {
    if (_done(items) ||
        items.keys.firstWhere((name) => items[name] == 'not-reported') != key) {
      _invalid = true;
    } else {
      items[key] = status;
    }
  }

  String? get problem {
    if (_invalid) return 'Invalid journey stage evidence';
    if (teardown.containsValue('failed')) return 'Journey teardown failed';
    if (!_done(teardown)) return 'Journey teardown unconfirmed';
    if (prerequisites.containsValue('failed'))
      return 'Journey prerequisite failed';
    if (!_finished || !_done(prerequisites) || _body == 'not-reported')
      return 'Incomplete journey stage evidence';
    if (_body == 'failed') return 'Journey body failed';
    if (assertions.containsValue('failed')) return 'Journey assertion failed';
    if (!_done(assertions)) return 'Journey assertions unconfirmed';
    return null;
  }

  Map<String, Object> describe() => {
    'source': 'consumer-test',
    'prerequisites': prerequisites,
    'body': _body,
    if (assertions.isNotEmpty) 'assertions': assertions,
    'teardown': teardown,
    if (_invalid) 'invalid': true,
  };
}
