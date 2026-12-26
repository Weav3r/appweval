// Optional Linux journey helper. Never use on real data or authentication UI.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Call after painting an explicitly keyed RepaintBoundary around reviewed,
/// synthetic content. The operator must also select its name on the command line.
Future<void> captureSynthetic(String name) async {
  if (Platform.environment['APPWEVAL_CAPTURE'] != name ||
      !RegExp(r'^[a-z][a-z0-9_-]{0,31}$').hasMatch(name))
    return;
  final boundary = _review(name);
  await _capture(name, boundary);
}

/// Structural check only. Never reads pixels or guarantees safe content.
bool eligibleSyntheticBoundary(String name) {
  try {
    _review(name);
    return true;
  } on StateError {
    return false;
  }
}

RenderRepaintBoundary _review(String name) {
  final matches = find.byKey(ValueKey<String>('appweval:$name')).evaluate();
  if (matches.length != 1 || matches.single.widget is! RepaintBoundary) {
    throw StateError('Expected one designated synthetic boundary');
  }
  void review(Element element) {
    final widget = element.widget;
    if (widget is EditableText ||
        widget is RawImage ||
        widget is Image ||
        widget is Texture ||
        widget is PlatformViewLink) {
      throw StateError('Synthetic capture refused');
    }
    element.visitChildren(review);
  }

  review(matches.single);
  final boundary = matches.single.renderObject as RenderRepaintBoundary;
  final size = boundary.size;
  if (size.isEmpty || !size.isFinite || size.width > 640 || size.height > 480) {
    throw StateError('Synthetic capture size refused');
  }
  return boundary;
}

Future<void> _capture(String name, RenderRepaintBoundary boundary) async {
  final image = await boundary.toImage(pixelRatio: 1);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) throw StateError('Missing synthetic pixels');
    final stride = image.width * 4;
    for (var y = 0; y < image.height; y++) {
      final row = data.buffer.asUint8List(
        data.offsetInBytes + y * stride,
        stride,
      );
      print(
        'APPWEVAL_PIXELS_V1:$name:${image.width}:${image.height}:$y:${base64Encode(row)}',
      );
    }
  } finally {
    image.dispose();
  }
}
