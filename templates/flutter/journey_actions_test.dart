import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'journey_actions.dart';

void main() {
  testWidgets('input, navigation, lazy scrolling and a semantic tap', (
    tester,
  ) async {
    const field = Key('field');
    const list = Key('list');
    var typed = '';
    var selected = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            return Scaffold(
              body: Column(
                children: [
                  TextField(key: field, onChanged: (value) => typed = value),
                  TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          body: ListView.builder(
                            key: list,
                            itemCount: 50,
                            itemExtent: 80,
                            itemBuilder: (_, i) => TextButton(
                              onPressed: () => selected = i == 30,
                              child: Text('Item $i'),
                            ),
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Next'),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
    final ui = JourneyActions(tester);
    await ui.enterText(find.byKey(field), 'synthetic');
    expect(typed, 'synthetic');
    await ui.tap(find.text('Next'));
    await ui.waitGone(find.byKey(field));
    final target = find.bySemanticsLabel('Item 30');
    await ui.scrollTo(target, viewport: find.byKey(list));
    await ui.tap(target);
    await ui.waitUntil(() => selected);
  });

  testWidgets('confirmation is bounded and never repeats an input', (
    tester,
  ) async {
    var edits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TextField(onChanged: (_) => edits++)),
      ),
    );
    final ui = JourneyActions(
      tester,
      timeout: const Duration(milliseconds: 500),
    );
    try {
      await ui.enterText(
        find.byType(TextField),
        'synthetic',
        accepted: () => false,
      );
      fail('Unconfirmed edit succeeded');
    } on JourneyFailure catch (error) {
      expect(error.state, 'not-accepted');
    }
    expect(edits, 1);
  });

  testWidgets('no global settling; ambiguous and blocked taps are never sent', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const CircularProgressIndicator(),
              for (var i = 0; i < 2; i++)
                TextButton(
                  onPressed: () => taps++,
                  child: const Text('duplicate'),
                ),
              IgnorePointer(
                child: TextButton(
                  onPressed: () => taps++,
                  child: const Text('blocked'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final ui = JourneyActions(
      tester,
      timeout: const Duration(milliseconds: 150),
    );
    await ui.waitFor(find.byType(CircularProgressIndicator));
    Future<void> fails(Future<void> action, String marker) async {
      try {
        await action;
        fail('Action unexpectedly succeeded');
      } on JourneyFailure catch (error) {
        expect(error.toString(), 'APPWEVAL_UI_V1:$marker');
      }
    }

    await fails(
      ui.waitGone(find.byType(CircularProgressIndicator)),
      '2:gone:still-present',
    );
    await fails(ui.tap(find.text('duplicate')), '3:tap:ambiguous');
    await fails(ui.tap(find.text('blocked')), '4:tap:not-hittable');
    await fails(
      ui.enterText(find.text('private-label'), 'private-value'),
      '5:input:missing',
    );
    await fails(ui.waitUntil(() => false), '6:condition:not-ready');
    await fails(
      ui.waitUntil(() => throw StateError('private')),
      '7:condition:exception',
    );
    expect(taps, 0);
  });
}
