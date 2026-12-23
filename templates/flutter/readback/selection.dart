import 'dart:convert';
import 'dart:io';
import '../journey_readback.dart';

// Independent decoder. No widget imports or application repository cache.
Future<void> main() => reportReadback(() async {
  final file = File('${Platform.environment['HOME']}/selection.json');
  if (!await file.exists()) return false;
  final stored = jsonDecode(await file.readAsString());
  return stored is Map &&
      stored['selected'] == true &&
      stored['writer'] is int &&
      stored['writer'] != pid;
});
