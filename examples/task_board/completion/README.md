# Todo completion event function

This is a separate Appwrite deployment, not the offline `backend` or an appwlocal route. The dedicated server offers Dart 3.5. Package **only** `lib/main.dart` and `pubspec.yaml`, with entrypoint `lib/main.dart`, build command `dart pub get`, runtime `dart-3.5`, timeout 15 seconds. No external packages, static keys, public execute roles, logging or schedule. Function ID `todo-completion` in `appweval-todo` uses Appwrite's per-execution `rows.read` and `rows.write` scopes. These scopes are project-wide; keep this project isolated.

The server rejected a TablesDB-style event subscription. Subscribe to `databases.todo.collections.tasks.documents.*.update` using the existing Appwrite CLI. Verify the exact project and organization, function configuration, ready deployment and active deployment ID separately. Do not deploy as part of verification.

The handler checks the event against the stored task and its exclusive ACL. A task ID is also the receipt ID. An insert conflict requires a separate read and validation, not an assumed success. The function never deletes anything. An operator must wait for the execution to finish and verify receipt ownership before retiring receipts, tasks and guest accounts in that order. This is not an atomic worker fence.

Offline contract test with Dart 3.5: `dart test/contract.dart`.
