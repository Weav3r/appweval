# Task board

The separate [Appwrite test project](APPWRITE.md) has a schema for Phase 4. These offline commands do not use it.

A small Linux Flutter app for testing appweval without a service, developer account or production data. Sign in as a synthetic guest, add a task, complete it and end the session. The session owns all of its records. Nothing survives a restart.

## Run

From `examples/task_board`, use Flutter 3.41.0 (Dart 3.11.0). The commands below assume that version and locked packages are already cached. The `.fvm/flutter_sdk` link is local to this checkout. If missing, create it with `mkdir -p .fvm && ln -s "$HOME/fvm/versions/3.41.0" .fvm/flutter_sdk` after confirming that SDK is installed. Do not replace an existing link.

```sh
export PATH="$PWD/.fvm/flutter_sdk/bin/cache/dart-sdk/bin:$PWD/.fvm/flutter_sdk/bin:$PATH"
(cd backend && dart pub get --offline --enforce-lockfile)
flutter pub get --offline --enforce-lockfile
flutter run --no-pub -d linux
```

## Verify

```sh
dart analyze
(cd backend && dart test test/tasks_test.dart test/tables_board_test.dart test/retirement_test.dart test/visibility_test.dart)
flutter test --no-pub test/board_test.dart
flutter test --no-pub -d linux integration_test/board_test.dart
```

The final command needs a graphical Linux session. The widget and native tests drive the same journey. They reject blank input, check the stored task, verify the worker receipt and confirm both tables are empty after sign-out. The backend tests also check session isolation, duplicate completion and an event arriving after cleanup.

To reproduce a failure after cleanup, deliberately expect two receipts. The first command should fail at `worker receipt count` with one actual receipt. The second should pass:

```sh
flutter test --no-pub --dart-define=EXPECTED_RECEIPTS=2 test/board_test.dart
flutter test --no-pub test/board_test.dart
```

From the appweval root, use the toolkit SDK (Dart 3.10.8) to check both packages:

```sh
dart bin/appweval.dart doctor --worktree . --config examples/task-board.yaml --json
```

## Boundaries

Riverpod supplies the run-local backend. `backend/lib/tasks.dart` exercises the Appwrite Dart SDK's anonymous-session call with a fake transport that accepts no other request. Tasks and completion receipts are in-memory maps, not Appwrite tables. `backend/lib/worker.dart` simulates delayed delivery on the event loop. The test probe reads storage independently of the UI, not through an independent service.

A second widget test injects `TablesBoard` from `backend/lib/tables_board.dart` using the same Riverpod provider. It exercises the Appwrite TablesDB SDK with `backend/lib/testing/fake_tables.dart` instead of HTTP. The default UI still uses `TaskBackend`. The SDK tests check request shapes, guest expiry and [paginated cleanup recovery](APPWRITE.md#offline-sdk-cleanup-and-recovery), not real access enforcement or durable remote persistence.

`backend/lib/main.dart` is a separate function smoke entrypoint. `POST /check` with `{"title":"Review"}` exercises a fresh guest and returns synthetic receipt and cleanup counts. Unit tests supply a fake context. The UI calls the same task logic directly, not over HTTP. The [appwlocal Docker check](../../docs/appwlocal.md) runs this handler in Dart 3.11. A separate opt-in build tests unauthenticated visibility on the real tables. Neither check proves authentication, writes or event delivery.
