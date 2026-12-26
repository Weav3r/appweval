// Optional test-only correlation. No transport, backend privileges or raw IDs
// in the report. Use one instance per invocation, including retries.
enum WorkerOutcome { completed, failed, unsupportedVersion }

class JourneyRequest {
  static const run = String.fromEnvironment('APPWEVAL_TRACE_RUN');
  static int _sequence = 0;
  int? _number, _tap, _status;
  bool _finished = false, _joined = false;

  /// Use as JourneyActions.tap(onDispatch: ...) only when this exact object
  /// is also wired into the callback under test. Never infer from timestamps.
  void bindTap(int step) {
    if (_number != null || _tap != null || step < 1 || step > 9999) {
      throw StateError('Invalid request origin');
    }
    _tap = step;
  }

  String? begin() {
    if (_number != null) throw StateError('Request already started');
    _number = ++_sequence;
    if (run.isEmpty || _number! > 9999) return null;
    _mark('request:$_number:invoke:started');
    if (_tap != null) _mark('origin:$_number:tap:$_tap');
    return '$run.$_number';
  }

  void _mark(String data) => print('APPWEVAL_TRACE_V1:$run:$data');

  /// Pass the actual returned header, never the sent value as a fallback.
  void finish({String? echo, int? status}) {
    if (_number == null || _finished) throw StateError('Unexpected reply');
    _finished = true;
    if (run.isEmpty || _number! > 9999) return;
    final linked = echo == '$run.$_number';
    final valid =
        status != null &&
        status >= 200 &&
        status < 600 &&
        (status < 300 || status >= 400);
    if (linked && valid) _status = status;
    final outcome = valid
        ? (linked ? 'http-$status' : 'unlinked')
        : (linked ? 'reply-error' : 'unconfirmed');
    _mark('request:$_number:invoke:$outcome');
  }

  /// Compare an invocation receipt with separately read execution, enqueue
  /// and terminal worker records. Call only after checking source ownership,
  /// run identity and unique lookup results. IDs never leave this process.
  void join({
    required int executionId,
    required ({int id, int status}) execution,
    required ({String request, int execution, String job}) enqueue,
    required ({String request, String job, WorkerOutcome outcome}) worker,
  }) {
    if (!_finished || _joined) throw StateError('Unexpected request receipt');
    _joined = true;
    if (run.isEmpty) return;
    if (_status == null ||
        executionId < 1 ||
        execution.id != executionId ||
        execution.status != _status ||
        enqueue.execution != executionId ||
        enqueue.request != '$run.$_number' ||
        worker.request != enqueue.request ||
        enqueue.job.trim().isEmpty ||
        enqueue.job.length > 128 ||
        worker.job != enqueue.job) {
      throw StateError('Unmatched request receipt');
    }
    final status = switch (worker.outcome) {
      WorkerOutcome.completed => 'completed',
      WorkerOutcome.failed => 'failed',
      WorkerOutcome.unsupportedVersion => 'unsupported-version',
    };
    _mark('receipt:$_number:worker:$status');
  }
}
