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

## Live guest entrypoint (operator only)

`flutter run --no-pub -d linux -t lib/live.dart` uses the dedicated [Todo project](APPWRITE.md), not the synthetic backend. Starting a session creates a **real anonymous account**. The guest SDK uses memory-only cookies. Tasks persist in TablesDB during the session, not across app restarts. End the session before closing the window to remove tracked tasks and sign out. This does not delete the account. An operator must verify cleanup and retire the test account using the Appwrite CLI. Do not use this entrypoint unattended. Interrupted sessions can leave records behind.

`integration_test/live_board_test.dart` is separate from offline checks. It requires an operator-verified target, a fresh `--dart-define=TODO_RUN=fx-<32 lowercase hex digits>` and `--dart-define=TODO_JOURNAL=<absolute private directory>` (empty, mode 0700). The two-session test records non-secret actor and task IDs for scoped CLI verification and account retirement. Never reuse a directory or treat the journal alone as deletion authority.

`--dart-define=TODO_RECEIPT_CHECK=true` is required. A third guest signs in first to check isolation. The [deployed completion worker](completion/README.md) creates the receipt automatically. Do not seed one. On `ready-N`, independently verify the completed task and owner grants. After `seen-N`, check successful event execution and the exact receipt ID, task link, run, owner and read-only ACL. Retire just that receipt with the CLI and confirm absence. Flutter waits for removal before deleting its task. Retire all three accounts after confirming both tables are clean. The same operator cleanup is needed for manual live sessions and interrupted tests. No deployment runs as part of verification.

## Verify

```sh
dart analyze
(cd backend && dart test)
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
