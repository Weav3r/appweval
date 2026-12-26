import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'function_test.dart' show functionScreen;
import 'journey_debug.dart';
import 'journey_function.dart';

Future<void> main() async {
  registerJourneyDebug({
    'check': () => find.text('Check'),
    'ready': () => find.text('Ready'),
    'failed': () => find.text('Failed'),
  });
  final function = await JourneyFunction.start(_reply);
  runApp(functionScreen(function.invoke));
}

JourneyReply _reply(Object? input) => (status: 200, body: {'ready': true});
