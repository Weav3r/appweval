import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'journey_actions.dart';
import 'journey_capture.dart';

const sample = 'synthetic-sample';

Widget formScreen() {
  var accepted = false;
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Column(
          children: [
            RepaintBoundary(
              key: const ValueKey('appweval:form'),
              child: TextField(onChanged: (text) => accepted = text == sample),
            ),
            TextButton(
              key: const ValueKey('submit'),
              onPressed: () {
                if (!accepted) return;
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(
                      body: Center(
                        child: RepaintBoundary(
                          key: ValueKey('appweval:receipt'),
                          child: ColoredBox(
                            color: Colors.green,
                            child: SizedBox.square(dimension: 40),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
              child: const Text('Submit'),
            ),
          ],
        ),
      ),
    ),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('synthetic input opens the receipt', (tester) async {
    await tester.pumpWidget(formScreen());
    expect(eligibleSyntheticBoundary('form'), isFalse);
    final ui = JourneyActions(tester);
    await ui.enterText(find.byType(EditableText), sample);
    await ui.tap(find.byKey(const ValueKey('submit')));
    await ui.waitFor(find.byKey(const ValueKey('appweval:receipt')));
    await ui.waitGone(find.byKey(const ValueKey('submit')));
    await captureSynthetic('receipt');
  });
}
