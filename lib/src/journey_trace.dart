// Runner arrival order, not a distributed clock. Never retain raw messages.
class JourneyTrace {
  final String run;
  JourneyTrace(this.run);
  static const _limit = 96;
  static final _ui = RegExp(
    r'^ui:([1-9][0-9]{0,3}):(wait|gone|condition|tap|input|scroll):(started|passed|failed)$',
  );
  static final _request = RegExp(
    r'^request:([1-9][0-9]{0,3}):invoke:(started|http-[245][0-9]{2}|reply-error|unlinked|unconfirmed)$',
  );
  static final _origin = RegExp(
    r'^origin:([1-9][0-9]{0,3}):tap:([1-9][0-9]{0,3})$',
  );
  static final _receipt = RegExp(
    r'^receipt:([1-9][0-9]{0,3}):worker:(completed|failed|unsupported-version)$',
  );
  final _clock = Stopwatch()..start();
  final _events = <Map<String, Object>>[];
  final _tests = <int, int>{};
  final _finished = <int>{};
  final _pending = <(int, String, int), String>{};
  final _requests = <int>{};
  final _origins = <int, int>{};
  final _echoed = <(int, int)>{};
  bool _truncated = false, _invalid = false;
  int? _failedTest;

  void _add(int id, String kind, String name, String status, [int? number]) {
    if (_events.length >= _limit) {
      _truncated = true;
      return;
    }
    _events.add({
      'ms': _clock.elapsedMilliseconds,
      'test': _tests.putIfAbsent(id, () => _tests.length + 1),
      'kind': kind,
      'name': name,
      if (number != null) 'number': number,
      if ((kind == 'request' || kind == 'worker') &&
          _origins.containsKey(number))
        'tapStep': _origins[number]!,
      if (kind == 'worker') 'link': 'consumer-matched-ids',
      if (kind == 'request' && status != 'started')
        'link': status.startsWith('http-') || status == 'reply-error'
            ? 'echoed-id'
            : 'unverified',
      'status': status,
    });
  }

  // Only names already checked against the manifest by JourneyEvidence.
  void stage(int id, String phase, String name, String status) =>
      _add(id, phase, name, status);

  void event(Map event) {
    final id = event['testID'];
    if (id is! int || _truncated) return;
    if (event['type'] == 'testDone') {
      if (_finished.contains(id)) {
        _invalid = true;
        return;
      }
      final failed = event['result'] != 'success';
      if (event['hidden'] == true && !failed) return;
      _add(
        id,
        'test',
        'end',
        failed
            ? 'failed'
            : event['skipped'] == true
            ? 'skipped'
            : 'passed',
      );
      if (!_truncated) {
        _finished.add(id);
        if (failed) _failedTest ??= _tests[id];
      }
      return;
    }
    final text = event['message'];
    const prefix = 'APPWEVAL_TRACE_V1:';
    if (event['type'] != 'print' || text is! String || !text.startsWith(prefix))
      return;
    final header = '$prefix$run:';
    if (_finished.contains(id) ||
        text.length > 128 ||
        !text.startsWith(header)) {
      _invalid = true;
      return;
    }
    final data = text.substring(header.length);
    final origin = _origin.firstMatch(data);
    if (origin != null) {
      final number = int.parse(origin[1]!);
      final tap = int.parse(origin[2]!);
      if (_pending[(id, 'request', number)] != 'invoke' ||
          _pending[(id, 'ui', tap)] != 'tap' ||
          _origins.containsKey(number)) {
        _invalid = true;
      } else {
        _origins[number] = tap;
      }
      return;
    }
    final receipt = _receipt.firstMatch(data);
    if (receipt != null) {
      final number = int.parse(receipt[1]!);
      if (!_echoed.remove((id, number))) {
        _invalid = true;
      } else {
        _add(id, 'worker', 'result', receipt[2]!, number);
      }
      return;
    }
    final ui = _ui.firstMatch(data);
    final match = ui ?? _request.firstMatch(data);
    if (match == null) {
      _invalid = true;
      return;
    }
    final kind = ui == null ? 'request' : 'ui';
    final number = int.parse(match[1]!);
    final name = ui == null ? 'invoke' : match[2]!;
    final status = match[ui == null ? 2 : 3]!;
    final key = (id, kind, number);
    if (status == 'started') {
      if (_pending.containsKey(key) || (ui == null && !_requests.add(number))) {
        _invalid = true;
        return;
      }
      _pending[key] = name;
    } else if (_pending[key] != name) {
      _invalid = true;
      return;
    } else {
      _pending.remove(key);
      if (kind == 'request' && status.startsWith('http-'))
        _echoed.add((id, number));
    }
    _add(id, kind, name, status, number);
  }

  Map<String, Object> describe() {
    int? last, first;
    for (var i = 0; i < _events.length; i++) {
      final e = _events[i];
      if (_failedTest != null && e['test'] != _failedTest) continue;
      // Worker outcomes, like HTTP statuses, may be expected negative controls.
      if (_failedTest != null &&
          e['kind'] != 'worker' &&
          e['status'] == 'failed') {
        first = i + 1;
        break;
      }
      if (e['kind'] != 'test' && e['status'] == 'passed') last = i + 1;
    }
    return {
      'source': 'consumer-test',
      'events': _events,
      if (last != null) 'lastPassed': last,
      if (first != null) 'firstFailed': first,
      if (_invalid) 'invalidMarkers': true,
      if (_truncated) 'truncated': true,
      if (_pending.isNotEmpty) 'unfinished': _pending.length,
    };
  }
}
