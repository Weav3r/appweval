import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Accept one bounded raster from one visible test, never a child-provided file,
/// filename, PNG chunk, compressed stream or metadata.
class SyntheticCapture {
  final String name;
  SyntheticCapture(this.name);
  static const _prefix = 'APPWEVAL_PIXELS_V1:';
  int? _test;
  int _width = 0, _height = 0, _row = 0;
  bool _invalid = false, _finished = false;
  final _rows = BytesBuilder(copy: false);

  void event(Map event) {
    if (_invalid) return;
    final id = event['testID'];
    if (event['type'] == 'testDone' && id != null && id == _test) {
      _finished = true;
      if (event['hidden'] != false ||
          event['skipped'] == true ||
          event['result'] != 'success')
        _invalid = true;
      return;
    }
    final text = event['message'];
    if (event['type'] != 'print' ||
        text is! String ||
        !text.startsWith(_prefix))
      return;
    if (_finished || id is! int || text.length > 3600 || !_accept(id, text))
      _invalid = true;
  }

  bool _accept(int id, String text) {
    final parts = text.substring(_prefix.length).split(':');
    if (parts.length != 5 || parts.first != name || parts[3] != '$_row')
      return false;
    if (_test == null) {
      _test = id;
      _width = int.tryParse(parts[1], radix: 10) ?? 0;
      _height = int.tryParse(parts[2], radix: 10) ?? 0;
      if (_width < 1 || _width > 640 || _height < 1 || _height > 480)
        return false;
    }
    if (id != _test ||
        parts[1] != '$_width' ||
        parts[2] != '$_height' ||
        _row >= _height)
      return false;
    final Uint8List pixels;
    try {
      pixels = base64Decode(parts.last);
    } on FormatException {
      return false;
    }
    if (pixels.length != _width * 4 || base64Encode(pixels) != parts.last)
      return false;
    // Flutter rawRgba is premultiplied. Flatten transparency onto white so
    // invisible channels cannot survive in the evidence.
    final scan = Uint8List(1 + _width * 3); // PNG filter 0
    var dest = 1;
    for (var i = 0; i < pixels.length; i += 4) {
      final alpha = pixels[i + 3];
      for (var c = 0; c < 3; c++) {
        if (pixels[i + c] > alpha) return false;
        scan[dest++] = pixels[i + c] + 255 - alpha;
      }
    }
    _rows.add(scan);
    _row++;
    return true;
  }

  bool get complete => !_invalid && _finished && _row == _height && _row > 0;
  int get width => _width;
  int get height => _height;

  Uint8List png() {
    if (!complete) throw StateError('Incomplete synthetic capture');
    final out = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
    Uint8List word(int n) =>
        (ByteData(4)..setUint32(0, n)).buffer.asUint8List();
    void chunk(String name, List<int> data) {
      final type = ascii.encode(name);
      var crc = 0xffffffff;
      for (final byte in type.followedBy(data)) {
        crc ^= byte;
        for (var bit = 0; bit < 8; bit++) {
          crc = (crc >> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
        }
      }
      out
        ..add(word(data.length))
        ..add(type)
        ..add(data)
        ..add(word(crc ^ 0xffffffff));
    }

    chunk('IHDR', [...word(_width), ...word(_height), 8, 2, 0, 0, 0]);
    chunk('IDAT', zlib.encode(_rows.toBytes()));
    chunk('IEND', const []);
    return out.toBytes();
  }
}
