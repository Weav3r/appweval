// Optional test support. Copy into integration_test/support/ and import from
// your Flutter tests. No appweval package or app-specific selectors required.
import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/widgets.dart' show EditableText;
import 'package:flutter_test/flutter_test.dart';

class JourneyFailure implements Exception {
  final int step;
  final String action;
  final String state;
  const JourneyFailure._(this.step, this.action, this.state);

  // Only fixed categories and the step number may reach the runner.
  @override
  String toString() => 'APPWEVAL_UI_V1:$step:$action:$state';
}

class JourneyActions {
  final WidgetTester tester;
  final Duration timeout;
  static const _interval = Duration(milliseconds: 50);
  int _step = 0;

  JourneyActions(this.tester, {this.timeout = const Duration(seconds: 10)}) {
    if (timeout <= Duration.zero || timeout > const Duration(minutes: 1)) {
      throw ArgumentError('Expected a positive timeout of at most one minute');
    }
  }

  /// Wait for exactly one onstage match, not for all animations to stop.
  Future<void> waitFor(Finder target) => _run('wait', () => _match(target));

  Future<void> waitGone(Finder target) =>
      _run('gone', () => target.evaluate().isEmpty ? null : 'still-present');

  /// The condition must be a synchronous, side-effect-free check.
  Future<void> waitUntil(bool Function() condition) =>
      _run('condition', () => condition() ? null : 'not-ready');

  Future<void> tap(Finder target, {void Function(int)? onDispatch}) => _run(
    'tap',
    () => _match(target, hit: true),
    perform: () {
      onDispatch?.call(_step);
      return tester.tap(target);
    },
  );

  /// Send once, then confirm the edit before moving to the next step.
  /// Supply [accepted] for formatted values or fields which unmount on edit.
  Future<void> enterText(
    Finder target,
    String value, {
    bool Function()? accepted,
  }) {
    final field = find.descendant(
      of: target,
      matching: find.byType(EditableText),
      matchRoot: true,
    );
    return _run(
      'input',
      () => _match(target, hit: true) ?? _match(field),
      perform: () async {
        await tester.showKeyboard(field);
        await tester.pump();
        await tester.enterText(field, value);
      },
      confirm: () {
        if (accepted != null) return accepted() ? null : 'not-accepted';
        final state = _match(field);
        if (state != null) return state;
        return tester.widget<EditableText>(field).controller.text == value
            ? null
            : 'not-accepted';
      },
    );
  }

  /// Drag only the named viewport, including when the target is built lazily.
  Future<void> scrollTo(
    Finder target, {
    required Finder viewport,
    Offset drag = const Offset(0, -200),
  }) {
    if (!drag.isFinite || drag == Offset.zero)
      throw ArgumentError('Invalid drag');
    return _run(
      'scroll',
      () => _match(viewport, hit: true) == null
          ? _match(target, hit: true)
          : 'viewport-unavailable',
      advance: () => tester.drag(viewport, drag),
    );
  }

  String? _match(Finder target, {bool hit = false}) {
    final matches = target.evaluate().take(2).length;
    if (matches == 0) return 'missing';
    if (matches > 1) return 'ambiguous';
    if (hit && target.hitTestable().evaluate().isEmpty) return 'not-hittable';
    return null;
  }

  Future<void> _run(
    String action,
    String? Function() observe, {
    Future<void> Function()? perform,
    String? Function()? confirm,
    Future<void> Function()? advance,
  }) async {
    final step = ++_step;
    const run = String.fromEnvironment('APPWEVAL_TRACE_RUN');
    void trace(String status) {
      if (run.isNotEmpty)
        print('APPWEVAL_TRACE_V1:$run:ui:$step:$action:$status');
    }

    trace('started');
    Never fail(String state) => throw JourneyFailure._(step, action, state);
    void checkFrame() {
      final error = tester.takeException();
      if (error == null) return;
      if (error is FlutterError &&
          error.message.startsWith('A RenderFlex overflowed by ')) {
        fail('layout-overflow');
      }
      fail('exception');
    }

    final clock = tester.binding.clock;
    final deadline = clock.fromNowBy(timeout);
    Future<void> wait(String? Function() check) async {
      while (true) {
        checkFrame();
        final state = check();
        if (state == null) return;
        final remaining = deadline.difference(clock.now());
        if (remaining <= Duration.zero) fail(state);
        if (advance != null &&
            (state == 'missing' || state == 'not-hittable')) {
          await advance();
        }
        await tester.pump(remaining < _interval ? remaining : _interval);
      }
    }

    try {
      await wait(observe);
      if (perform != null) {
        await perform();
        await tester.pump();
        checkFrame();
        if (confirm != null) await wait(confirm);
      }
      trace('passed');
    } on JourneyFailure {
      trace('failed');
      rethrow;
    } catch (_) {
      trace('failed');
      fail('exception');
    }
  }
}
