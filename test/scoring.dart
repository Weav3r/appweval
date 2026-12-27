import 'package:appweval/src/scoring.dart';

void checkScoring() {
  const pass = <String, Object>{
    'outcome': 'passed',
    'passed': 2,
    'failed': 0,
    'skipped': 0,
    'cleanup': 'sandbox exited',
  };
  final fail = {...pass, 'outcome': 'failed', 'passed': 1, 'failed': 1};
  final retried = scoreCheck(2, [fail, pass]);
  if (retried['outcome'] != 'failed' ||
      retried['flaky'] != true ||
      (retried['attempts'] as List).first != fail) {
    throw StateError('Retry hid the first failure');
  }
  for (final change in [
    {'skipped': 1},
    {'passed': 0},
    {'passed': 3},
    {'outcome': 'cancelled'},
    {'outcome': 'error'},
    {'cleanup': 'unknown'},
    {'failed': 1},
  ]) {
    if (scoreCheck(2, [
          {...pass, ...change},
        ])['outcome'] !=
        'blocked')
      throw StateError('Incomplete acceptance passed');
  }
  if (verdict(['passed', 'failed', 'passed']) != 'failed' ||
      verdict(['passed', 'blocked']) != 'blocked' ||
      verdict([]) != 'blocked' ||
      verdict(['passed', 'passed']) != 'passed') {
    throw StateError('Mandatory result lost');
  }
  for (final attempts in <List<Map<String, Object>>>[
    [],
    [pass, pass],
    [fail, fail, pass],
  ]) {
    try {
      scoreCheck(2, attempts);
    } on FormatException {
      continue;
    }
    throw StateError('Unexpected attempt count');
  }
}
