# appweval

Read-only, offline diagnostics for Flutter and Appwrite worktrees. `doctor` checks the selected checkout and declared package prerequisites. It **does not run tests**, verify a device or authorize a backend.

For a small runnable example, start with [Task board](examples/task_board/README.md). It has a Flutter client, an offline Dart backend and a native Linux test. It needs no Appwrite project.

## Try it

Use Linux with `/usr/bin/git` (tested with Git 2.56), standalone Dart 3.10.8 and the locked toolkit dependencies. Run from appweval, not a consumer package. For the local prototype SDK, first run `export PATH="$PWD/.dart_tool/prototype/dart-sdk/bin:$PATH"` if present.

```sh
dart pub get --offline --enforce-lockfile  # requires a populated pub cache
dart bin/appweval.dart init --dry-run --project ../simple_school_report --json
dart bin/appweval.dart doctor --project ../simple_school_report \
  --config examples/school-report.yaml --link ../appw_functions/school_functions/phoenix \
  --appwlocal ../appwlocal --profile offline --json
dart bin/appweval.dart doctor --worktree ../rfg_app/.worktrees/care-note-read-reuse \
  --config examples/rfg.yaml --appwlocal ../appwlocal --json
```

Both commands print one JSON object. Exit 0 means dry-run succeeded or all required prerequisites passed. Inspect individual optional blockers. Exit 2 means blocked or invalid input; 3 means Git unavailable. See [configuration and limits](docs/discovery.md).

## Self-tests

```sh
dart analyze bin lib test
dart test/self_test.dart
dart test/cancel_probe.dart
dart compile exe bin/appweval.dart -o .dart_tool/appweval
dart test/self_test.dart .dart_tool/appweval
dart compile exe test/cancel_probe.dart -o .dart_tool/cancel
.dart_tool/cancel
```

Tests use temporary worktrees, a synthetic SDK and loopback HTTP fakes. The cancellation probe stops its own sleep process. No live service, Flutter installation or credentials are required for self-tests.

See [progress](PROGRESS.md), [pilots](docs/pilots.md), [decisions](docs/decisions.md), [safety](SECURITY.md) and the [implementation checklist](IMPLEMENTATION_PLAN.md).
