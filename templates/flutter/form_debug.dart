import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'form_test.dart' show formScreen, sample;
import 'journey_debug.dart';

void main() {
  registerJourneyDebug(
    {
      'field': () => find.byType(EditableText),
      'submit': () => find.byKey(const ValueKey('submit'), skipOffstage: false),
      'form': () => find.byKey(const ValueKey('appweval:form')),
      'receipt': () => find.byKey(const ValueKey('appweval:receipt')),
    },
    syntheticInputs: const {'field': sample},
    boundaries: const {'form', 'receipt'},
  );
  runApp(formScreen());
}
