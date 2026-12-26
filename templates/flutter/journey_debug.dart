// Integration-test support only. Never import from a production entry point.
import 'dart:convert';
import 'dart:developer' as developer;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'journey_capture.dart';

/// Register only public, synthetic targets. No arbitrary finder expressions,
/// widget descriptions, field values or exception strings cross the protocol.
void registerJourneyDebug(
  Map<String, Finder Function()> targets, {
  Map<String, String> syntheticInputs = const {},
  Set<String> boundaries = const {},
}) {
  if (!kDebugMode || !const bool.fromEnvironment('APPWEVAL_DEBUG')) {
    throw StateError('Expected an appweval debug launch');
  }
  final allowed = Map<String, Finder Function()>.unmodifiable(targets);
  final inputs = Map<String, String>.unmodifiable(syntheticInputs);
  final reviewed = Set<String>.unmodifiable(boundaries);
  if (!allowed.keys.toSet().containsAll({...inputs.keys, ...reviewed}) ||
      inputs.values.any((value) => value.isEmpty || value.length > 256) ||
      allowed.isEmpty ||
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
  // Preserve the app's handling decision. A child isolate has its own error
  // channel; never imply that observing the root covers the whole process.
  final dispatcher = controller.binding.platformDispatcher;
  final previousAsync = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    status = 'root-isolate-error';
    return previousAsync?.call(error, stack) ?? false;
  };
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
      final name = args['target'];
      final lookup = allowed[name];
      if (name == null || lookup == null) return reply('refused');
      await controller.pump();
      if (action == 'boundary') {
        return reply(
          reviewed.contains(name) && eligibleSyntheticBoundary(name)
              ? 'eligible'
              : 'refused',
        );
      }
      final target = lookup();
      final count = target.evaluate().take(2).length;
      if (count == 0) return reply('missing');
      if (count != 1) return reply('ambiguous');
      final element = target.evaluate().single;
      if (action == 'route') {
        return reply(switch (ModalRoute.isCurrentOf(element)) {
          true => 'current',
          false => 'inactive',
          null => 'no-route',
        });
      }
      if (action == 'semantics') {
        final handle = controller.ensureSemantics();
        try {
          await controller.pump();
          final flags = controller
              .getSemantics(target)
              .getSemanticsData()
              .flagsCollection;
          if (flags.isObscured) return reply('obscured');
          if (flags.isTextField)
            return reply(flags.isReadOnly ? 'read-only' : 'editable');
          return reply(flags.isButton ? 'button' : 'other');
        } finally {
          handle.dispose();
        }
      }
      if (target.hitTestable().evaluate().isEmpty) return reply('not-hittable');
      if (action == 'fill') {
        final value = inputs[name];
        if (value == null ||
            element is! StatefulElement ||
            element.state is! EditableTextState)
          return reply('refused');
        final state = element.state as EditableTextState;
        final field = state.widget;
        if (field.obscureText ||
            field.readOnly ||
            !field.focusNode.canRequestFocus ||
            ModalRoute.isCurrentOf(element) != true)
          return reply('refused');
        state.userUpdateTextEditingValue(
          TextEditingValue(
            text: value,
            selection: TextSelection.collapsed(offset: value.length),
          ),
          SelectionChangedCause.keyboard,
        );
        await controller.pump();
        return reply(
          state.mounted &&
                  identical(state.widget.controller, field.controller) &&
                  field.controller.text == value
              ? 'accepted'
              : 'rejected',
        );
      }
      if (action == 'inspect') return reply('hittable');
      if (action != 'tap') return reply('refused');
      await controller.tap(target);
      await controller.pump();
      return reply('tapped');
    } catch (_) {
      return reply('exception');
    }
  });
}
