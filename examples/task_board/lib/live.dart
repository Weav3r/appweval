import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:task_backend/guest_board.dart';
import 'main.dart';

// Explicit entrypoint, never selected by the offline app or a YAML profile.
void main() {
  final random = Random.secure();
  final run =
      'fx-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  runApp(
    ProviderScope(
      overrides: [backendProvider.overrideWithValue(GuestBoard(runId: run))],
      child: const TaskBoard(live: true),
    ),
  );
}
