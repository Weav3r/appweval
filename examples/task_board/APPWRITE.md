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

Both tables have row security enabled. `tasks` grants only `create("users")` at table level. This includes signed-in anonymous guests. `completion_receipts` has no table-wide permissions.

| Table | Columns (type; required; maximum length where applicable) | Index |
| --- | --- | --- |
| `tasks` | `runId` (string; required; 36), `ownerId` (string; required; 36), `title` (string; required; 80), `done` (boolean; required) | `by_run_owner`: key on `runId`, `ownerId` |
| `completion_receipts` | `runId` (string; required; 36), `ownerId` (string; required; 36), `taskId` (string; required; 36) | `by_run_owner`: key on `runId`, `ownerId`; `by_task`: unique key on `taskId` |

Use Appwrite's system row IDs and system creation/update timestamps; do not add application-managed substitutes for them. The table definitions above do not establish foreign-key behavior.

## Owner access

On task creation, grant `read`, `update` and `delete` on the row only to the authenticated user. Only trusted code should write receipts, with read access for the owner. Appwrite enforces row permissions, not a match between `ownerId` and the session. A client with create access supplies its own data and permissions. Do not trust `ownerId`, `runId` or a client-written `done` flag as proof of ownership or authorization to issue a receipt.

`backend/lib/tables_board.dart` exercises these requests using synthetic guests and an offline SDK transport. It tracks confirmed allocations, queues operations per session and refuses cleanup after an uncertain allocation. The UI list is a session cache. The SDK test adapter expires synthetic guest access after ten minutes, but permits the evaluator to finish cleanup. This is not live session enforcement. Do not substitute a privileged client in Flutter.

## Live two-guest check

In one operator-approved run, two separate anonymous sessions each created, read, edited and deleted one owner-scoped task through the client API. Each run-filtered list contained only the caller's task. In both directions, foreign GET returned 404 and foreign PATCH and DELETE returned 401. Independent CLI reads confirmed the original rows were intact. After owner deletion the CLI verified no matching tasks or receipts, removed both temporary accounts and verified absence. Both sessions then returned 401 on account lookup.

Separate [native Flutter runs](README.md#live-guest-entrypoint-operator-only) verified persistence, completion and sign-out. Two receipt-enabled runs with two guests each confirmed that a CLI-created receipt was visible to its owner, a second row for the same task conflicted and deletion was visible to Flutter. A further run confirmed that a third guest saw neither receipt in its list while owners could still read them. Those early runs predated automatic delivery. The [completion function](completion/README.md) now handles task updates. Two subsequent native runs verified four successful events and four owner-visible receipts without CLI seeding. A separate guest saw no receipts. The operator verified and retired each receipt before Flutter removed its task.

## Offline SDK cleanup and recovery

`TablesSession.previewCleanup()` scans both tables without writing. It filters by run and owner, sorts by row ID, and follows `cursorAfter` in pages of 25. An untracked row is a blocker even when its labels match. `close()` fences new jobs and checks the full inventory before deleting any row. It compares row IDs, sequences, owner-only permissions and receipt links, then reads back each deletion and checks for residue.

`TablesBoard(transport, journalDirectory: directory)` writes an allocation intent before each create and atomically replaces it with the confirmed row sequence after acknowledgement. It freezes the inventory before deletion. Use a trusted, private, canonical directory (mode 0700). Keep the session's `cleanupHandle` for `TablesBoard.recover(transport, directory, handle)` after interruption. Recovery uses the retained offline store, checks missing IDs individually and refuses unexpected or replaced rows. The journal contains synthetic IDs and sequences, not task titles or sessions. The caller owns journal retention. No journal is written by the default widget test.

An `.active` inventory without a pending write can be recovered before `close()`. An unacknowledged create blocks recovery of the whole inventory for review, even if a matching row exists. Once the `.json` retirement snapshot exists, the original session cannot start another write. Keep both files and the `.lock` together. The local lock covers cooperating processes and one Dart isolate per process. The unsigned inventory cannot authorize remote deletion, and the local queue cannot fence real Appwrite workers.

## Cleanup order

Fence outstanding work. For verified run-owned records only, remove receipts before tasks, verify both run-and-owner scopes are empty, and end the temporary sessions. Leave the project, database, tables and indexes intact. Stop and report residue if ownership is uncertain.
