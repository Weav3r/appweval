import 'main.dart' as synthetic;
import 'visibility.dart';

// Alternate entrypoint, never part of the normal Task board smoke workspace.
Future<dynamic> main(dynamic context) async {
  final dynamic request = context.req;
  if (request.path != '/public-visibility') return synthetic.main(context);
  if (request.method != 'POST' || request.bodyText != 'check-appweval-todo') {
    return context.res.json({'error': 'Unexpected visibility request'}, 400);
  }
  final passed = await checkPublicVisibility();
  return context.res.json({'publicRowsHidden': passed}, passed ? 200 : 502);
}
