import 'config.dart';

// An attempt is never promoted by a later success. Non-test outcomes are
// inconclusive, not behavioural regressions or partial credit.
Map<String, Object> scoreCheck(
  int expected,
  List<Map<String, Object>> attempts,
) {
  if (expected < 1 || attempts.isEmpty || attempts.length > 2)
    block('Invalid attempts');
  String classify(Map a) {
    if (a['cleanup'] != 'sandbox exited') return 'blocked';
    if (a['outcome'] == 'failed' && a['failed'] is int && a['failed'] > 0)
      return 'failed';
    if (a['outcome'] == 'passed' &&
        a['passed'] == expected &&
        a['skipped'] == 0 &&
        a['failed'] == 0)
      return 'passed';
    return 'blocked';
  }

  final first = classify(attempts.first);
  if (attempts.length == 2 && first != 'failed') block('Unexpected retry');
  return {
    'outcome': first,
    'expected': expected,
    'attempts': attempts,
    'flaky': attempts.length == 2 && classify(attempts.last) == 'passed',
  };
}

String verdict(Iterable<String> outcomes) {
  if (outcomes.contains('failed')) return 'failed';
  return outcomes.isNotEmpty && outcomes.every((v) => v == 'passed')
      ? 'passed'
      : 'blocked';
}
