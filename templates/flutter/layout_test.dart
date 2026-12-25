import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'journey_actions.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('narrow layout detects overflow before accepting a match', (
    tester,
  ) async {
    const target = Key('target');
    const item = SizedBox(key: target, width: 120, height: 32);
    Widget frame(Widget child) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(width: 80, child: Row(children: [child])),
      ),
    );
    final ui = JourneyActions(tester);
    await tester.pumpWidget(frame(item));
    await expectLater(
      ui.waitFor(find.byKey(target)),
      throwsA(
        isA<JourneyFailure>().having(
          (e) => e.state,
          'state',
          'layout-overflow',
        ),
      ),
    );
    await tester.pumpWidget(frame(const Flexible(child: item)));
    await ui.waitFor(find.byKey(target));
    expect(tester.getSize(find.byKey(target)).width, 80);
  });
}
