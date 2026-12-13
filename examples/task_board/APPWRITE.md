# Task board test project

The operator-approved console setup is separate from the offline app. The console showed anonymous sign-in enabled and all columns and indexes available. These checks do not prove guest access or authorize live operations. Keep credentials out of the example.

## Appwrite CLI project link

[`appwrite.config.json`](appwrite.config.json) is a settings-only snapshot from `appwrite pull settings` against the existing project. The CLI selected the expected project and organization with `project get --raw --config-file <path>` without a project environment override. The two `tablesdb get-table` calls checked metadata only. In CLI 28.19.0 a table reports `databaseId`, while a row reports `$databaseId`.

This file contains no credentials or row data. It is not an allowlist or a deployment manifest. Review changes before committing any refresh, especially authentication settings and mock numbers. Do not push this snapshot as part of verification.

## Project and authentication

- Organization: Test Org.
- Project: `appweval-todo`.
- Authentication: anonymous guest sessions. Trusted code must derive `ownerId` from the authenticated user, not a request field.
- TablesDB: ID `todo`, display name `Todo`.

## Tables

Both tables have row security enabled and no table-wide permissions.

| Table | Columns (type; required; maximum length where applicable) | Index |
| --- | --- | --- |
| `tasks` | `runId` (string; required; 36), `ownerId` (string; required; 36), `title` (string; required; 80), `done` (boolean; required) | `by_run_owner`: key on `runId`, `ownerId` |
| `completion_receipts` | `runId` (string; required; 36), `ownerId` (string; required; 36), `taskId` (string; required; 36) | `by_run_owner`: key on `runId`, `ownerId`; `by_task`: unique key on `taskId` |

Use Appwrite's system row IDs and system creation/update timestamps; do not add application-managed substitutes for them. The table definitions above do not establish foreign-key behavior.

## Intended access model (not verified)

A trusted server should create task rows with per-owner read access and no client write access. Only trusted code should write receipts. `backend/lib/tables_board.dart` exercises these requests using synthetic guests and an offline SDK transport. It tracks confirmed allocations, queues operations per session and refuses cleanup after an uncertain allocation. The UI list is a session cache. The SDK test adapter expires synthetic guest access after ten minutes, but permits the evaluator to finish cleanup. This is not live session enforcement. Do not substitute a privileged client in Flutter.

## Two-guest scenarios to exercise later

After verifying the target and runtime, use two separately signed-in anonymous guests, A and B. Check both owners within one run and repeat with a different run ID (at most 36 characters):

1. Have each guest create tasks through the server and read their own rows. Check that queries do not mix owners or runs.
2. Try reading each other's task rows and confirm access is denied. Try client-side task creation/update and receipt creation and confirm the intended server-only restrictions. A denial should be observed, not inferred from this document.
3. Have trusted server behavior create a receipt for a task, then verify the unique `by_task` constraint prevents a second receipt for that task. Verify receipt reads are limited to the intended owner policy before relying on them.

These are planned checks, not reported results. The schema alone cannot guarantee tenant isolation, ownership validation, or server trust.

## Offline SDK cleanup and recovery

`TablesSession.previewCleanup()` scans both tables without writing. It filters by run and owner, sorts by row ID, and follows `cursorAfter` in pages of 25. An untracked row is a blocker even when its labels match. `close()` fences new jobs and checks the full inventory before deleting any row. It compares row IDs, sequences, owner-only permissions and receipt links, then reads back each deletion and checks for residue.

`TablesBoard(transport, journalDirectory: directory)` writes an allocation intent before each create and atomically replaces it with the confirmed row sequence after acknowledgement. It freezes the inventory before deletion. Use a trusted, private, canonical directory (mode 0700). Keep the session's `cleanupHandle` for `TablesBoard.recover(transport, directory, handle)` after interruption. Recovery uses the retained offline store, checks missing IDs individually and refuses unexpected or replaced rows. The journal contains synthetic IDs and sequences, not task titles or sessions. The caller owns journal retention. No journal is written by the default widget test.

An `.active` inventory without a pending write can be recovered before `close()`. An unacknowledged create blocks recovery of the whole inventory for review, even if a matching row exists. Once the `.json` retirement snapshot exists, the original session cannot start another write. Keep both files and the `.lock` together. The local lock covers cooperating processes and one Dart isolate per process. The unsigned inventory cannot authorize remote deletion, and the local queue cannot fence real Appwrite workers.

## Cleanup order

Fence outstanding work. For verified run-owned records only, remove receipts before tasks, verify both run-and-owner scopes are empty, and end the temporary sessions. Leave the project, database, tables and indexes intact. Stop and report residue if ownership is uncertain.
