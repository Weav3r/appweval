import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'sandbox.dart';
import 'debug_session.dart';
import 'journey_evidence.dart';
import 'journey_trace.dart';
import 'synthetic_capture.dart';

// Child output may contain credentials, personal data or terminal escapes.
// Only protocol counts, fixed diagnostics and explicitly requested synthetic
// pixels cross the evidence boundary.
class Events {
  final bool journey;
  final JourneyEvidence? stages;
  final SyntheticCapture? capture;
  final JourneyTrace? trace;
  Events({this.journey = false, this.stages, this.capture, this.trace});
  int passed = 0, skipped = 0, failed = 0;
  bool? done;
  String? hint;
  final _journeyHints = <int, String>{};
  String? _journeyFailure;
  static final _targetMarker = RegExp(
    r'^APPWEVAL_TARGET_V1:(expectation|bindings|account-client|database|function|timeout|session|actor|tenant)$',
    multiLine: true,
  );
  static final _uiMarker = RegExp(
    r'^APPWEVAL_UI_V1:([1-9][0-9]{0,3}):(wait|gone|condition|tap|input|scroll):'
    r'(missing|ambiguous|not-hittable|still-present|not-ready|not-accepted|viewport-unavailable|layout-overflow|exception)$',
    multiLine: true,
  );

  void line(String text) {
    final expected = RegExp(r'Expected: <([0-9])>').firstMatch(text);
    final actual = RegExp(r'Actual: <([0-9])>').firstMatch(text);
    if (expected != null && actual != null) {
      hint = 'Expected: <${expected[1]}> Actual: <${actual[1]}>';
    }
    if (text.contains('Error:') || text.contains('Compilation failed'))
      hint ??= 'Compilation error';
    if (!text.startsWith('{')) return;
    Object? event;
    try {
      event = jsonDecode(text);
    } on FormatException {
      return;
    }
    if (event is! Map) return;
    stages?.event(event, record: trace?.stage);
    trace?.event(event);
    if (journey) capture?.event(event);
    final testId = event['testID'];
    if (journey &&
        testId is int &&
        failed == 0 &&
        _journeyHints.length < 64 &&
        (event['type'] == 'print' || event['type'] == 'error')) {
      final message = event[event['type'] == 'print' ? 'message' : 'error'];
      if (message is String) {
        final target = _targetMarker.firstMatch(message);
        final match = _uiMarker.firstMatch(message);
        if (target != null) {
          _journeyHints[testId] = 'Journey target check failed: ${target[1]}';
        } else if (match != null) {
          _journeyHints[testId] =
              'UI step ${match[1]} (${match[2]}): ${match[3]}';
        }
      }
    }
    if (event['type'] == 'done') done = event['success'] == true;
    if (event['type'] == 'error') {
      if (journey &&
          event['error'] is String &&
          (event['error'] as String).contains('Build process failed')) {
        hint = 'Linux desktop build failed';
      }
      hint ??= event['isFailure'] == true ? 'Assertion failed' : 'Test error';
    }
    if (event['type'] == 'testDone') {
      final marker = _journeyHints.remove(testId);
      if (event['result'] != 'success') {
        if (failed == 0) _journeyFailure = marker;
        failed++;
      } else if (event['skipped'] == true) {
        skipped++;
      } else if (event['hidden'] == false) {
        passed++;
      }
    }
    if (!journey && event['Action'] != null) {
      final action = event['Action'];
      if (event['Test'] == null) {
        if (action == 'pass' || action == 'fail' || action == 'skip')
          done = action == 'pass';
      } else if (action == 'pass') {
        passed++;
      } else if (action == 'skip') {
        skipped++;
      } else if (action == 'fail') {
        failed++;
      }
    }
  }

  Map<String, Object> result(
    int code, {
    String? stopped,
    bool analyze = false,
  }) {
    final testOutcome = switch (stopped) {
      'cancelled' => 'cancelled',
      != null => 'error',
      _ when analyze => code == 0 ? 'passed' : 'failed',
      _ when failed > 0 => 'failed',
      _ when skipped > 0 => 'skipped',
      _ when code != 0 || done != true => 'error',
      _ when passed == 0 => 'blocked',
      _ when stages?.problem != null => 'error',
      _ => 'passed',
    };
    final missingCapture =
        testOutcome == 'passed' && capture?.complete == false;
    return {
      'outcome': missingCapture ? 'error' : testOutcome,
      'exitCode': code,
      'passed': passed,
      'failed': failed,
      'skipped': skipped,
      if (stages != null) 'stages': stages!.describe(),
      if (trace != null) 'timeline': trace!.describe(),
      if (missingCapture) 'reason': 'Synthetic capture missing or invalid',
      if (testOutcome != 'passed')
        'reason':
            stopped ??
            (failed > 0 ? _journeyFailure : null) ??
            (stages?.started == true ? stages?.problem : null) ??
            hint ??
            stages?.problem ??
            (analyze
                ? 'Analyzer failed'
                : failed > 0
                ? 'Test failed'
                : skipped > 0
                ? 'Required tests skipped'
                : passed == 0
                ? 'No successful tests'
                : 'Incomplete test protocol'),
    };
  }
}

class Runner {
  Process? _active;
  bool cancelled = false;
  void cancel() {
    cancelled = true;
    _active?.kill(ProcessSignal.sigkill);
  }

  Future<Map<String, Object>> run(
    Sandbox sandbox,
    Duration timeout, {
    bool analyze = false,
    String? traceRun,
    void Function(Map<String, Object>)? onProgress,
  }) async {
    final watch = Stopwatch()..start();
    final events = Events(
      journey: sandbox.journey,
      trace: traceRun == null ? null : JourneyTrace(traceRun),
      capture: sandbox.capture,
      stages: sandbox.scenario?.tracked == true
          ? JourneyEvidence(sandbox.scenario!)
          : null,
    );
    final child = await Process.start(
      '/usr/bin/bwrap',
      sandbox.launchArgs(traceRun),
      includeParentEnvironment: false,
    );
    _active = child;
    if (!sandbox.debug) unawaited(child.stdin.close());
    String? stopped;
    void stop(String cause) {
      stopped ??= cause;
      child.kill(ProcessSignal.sigkill);
    }

    final session = sandbox.debug
        ? DebugSession(
            stdin,
            (message) {
              try {
                child.stdin.writeln(message);
              } on StateError {
                stop('Debug channel closed');
              }
            },
            stderr.writeln,
            stop,
          )
        : null;
    if (session != null) {
      unawaited(
        child.stdin.done.catchError((Object _) {
          stop('Debug channel closed');
        }),
      );
    }
    if (cancelled) stop('cancelled');
    final timer = Timer(timeout, () => stop('timeout'));
    // Sample protocol counts and bounded traces, never the child output. Do
    // not write on every line or generate heartbeats for stalled processes.
    var previous = (0, 0, 0, 0);
    final progress = onProgress == null || session != null
        ? null
        : Timer.periodic(const Duration(seconds: 1), (timer) {
            final timeline = events.trace?.describe();
            final latest = (
              events.passed,
              events.failed,
              events.skipped,
              (timeline?['events'] as List?)?.length ?? 0,
            );
            if (previous == latest) return;
            previous = latest;
            try {
              onProgress({
                'passed': events.passed,
                'failed': events.failed,
                'skipped': events.skipped,
                if (timeline != null) 'timeline': timeline,
              });
            } on FileSystemException {
              timer.cancel();
              stop('evidence unavailable');
            } on FormatException {
              timer.cancel();
              stop('evidence unavailable');
            }
          });
    var bytes = 0;
    Stream<List<int>> bounded(Stream<List<int>> input) async* {
      await for (final chunk in input) {
        bytes += chunk.length;
        if (bytes > 16 * 1024 * 1024) {
          stop('output limit exceeded');
          return;
        }
        yield chunk;
      }
    }

    final out = bounded(child.stdout)
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach(session?.line ?? events.line);
    final err = bounded(child.stderr)
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach((s) {
          if (s.startsWith('bwrap:')) stopped ??= 'sandbox unavailable';
          if (s.contains('read-only') || s.contains('Read-only file system'))
            events.hint ??= 'Sandbox write refused';
          if (s.contains('Error:')) events.hint ??= 'Compilation error';
        });
    try {
      final code = await child.exitCode;
      await Future.wait([out, err]);
      if (sandbox.journey && code == 125)
        stopped ??= 'Headless display unavailable';
      final reason = cancelled ? 'cancelled' : stopped;
      return {
        ...?session?.result(code, reason),
        if (session == null)
          ...events.result(code, stopped: reason, analyze: analyze),
        'durationMs': watch.elapsedMilliseconds,
      };
    } finally {
      timer.cancel();
      progress?.cancel();
      _active = null;
      if (session != null) {
        await session.close();
        // A cancelled sandbox may already have closed the pipe. The done
        // listener above handles channel failures while the child is alive.
        try {
          await child.stdin.close();
        } on IOException {
          // Preserve the recorded process outcome.
        }
      }
    }
  }
}
