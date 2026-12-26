// Integration-test support only. Never import from a production entry point.
import 'dart:convert';
import 'dart:developer' as developer;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Register only public, synthetic targets. No arbitrary finder expressions,
/// widget descriptions, field values or exception strings cross the protocol.
void registerJourneyDebug(Map<String, Finder Function()> targets) {
  if (!kDebugMode || !const bool.fromEnvironment('APPWEVAL_DEBUG')) {
    throw StateError('Expected an appweval debug launch');
  }
  final allowed = Map<String, Finder Function()>.unmodifiable(targets);
  if (allowed.isEmpty ||
      allowed.length > 64 ||
      allowed.keys.any(
        (name) => !RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(name),
      )) {
    throw ArgumentError('Invalid public debug targets');
  }
  final controller = LiveWidgetController(
    WidgetsFlutterBinding.ensureInitialized(),
  );
  final previous = FlutterError.onError;
  var status = 'ready';
  FlutterError.onError = (details) {
    final error = details.exception;
    status =
        error is FlutterError &&
            error.message.startsWith('A RenderFlex overflowed by ')
        ? 'layout-overflow'
        : 'framework-error';
    previous?.call(details);
  };
  developer.ServiceExtensionResponse reply(String state) =>
      developer.ServiceExtensionResponse.result(jsonEncode({'state': state}));
  developer.registerExtension('ext.appweval.control', (_, args) async {
    try {
      final action = args['action'];
      if (action == 'status') return reply(status);
      final lookup = allowed[args['target']];
      if (lookup == null || (action != 'inspect' && action != 'tap'))
        return reply('refused');
      await controller.pump();
      final target = lookup();
      final count = target.evaluate().take(2).length;
      if (count == 0) return reply('missing');
      if (count != 1) return reply('ambiguous');
      if (target.hitTestable().evaluate().isEmpty) return reply('not-hittable');
      if (action == 'inspect') return reply('hittable');
      await controller.tap(target);
      await controller.pump();
      return reply('tapped');
    } catch (_) {
      return reply('exception');
    }
  });
}
