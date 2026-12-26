// Run without an appweval journey, or as a profile/product refusal probe.
import '../templates/flutter/journey_function.dart';

Future<void> main() async {
  try {
    final function = await JourneyFunction.start(
      (_) => (status: 200, body: null),
    );
    await function.close();
  } on StateError catch (error) {
    if (error.message == 'Expected an appweval Linux debug journey') return;
    rethrow;
  }
  throw StateError('Synthetic endpoint enabled outside a debug journey');
}
