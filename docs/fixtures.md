# Local synthetic fixtures

`fixture preflight --todo` checks the [Task board project link](target-policy.md#task-board-only) against the trusted toolkit's allowlist. Without `--todo`, pilot preflight remains blocked pending approved targets. It neither creates fixtures nor authorizes access. The remaining `fixture` and `cleanup` commands exercise the lifecycle against a private JSON store. They do not seed Task board, School Report, RFG or Appwrite. There are no logins, external IDs, project paths or network calls. The actor and membership are synthetic records, not sessions.

```sh
cli=.dart_tool/appweval
"$cli" fixture plan
id=$("$cli" fixture prepare | jq -er .fixture) || exit 1
"$cli" fixture verify --run "$id"
"$cli" fixture describe --run "$id"
"$cli" cleanup --run "$id" --dry-run
"$cli" cleanup --run "$id" --apply
"$cli" fixture verify-clean --run "$id"
```

`fixture cycle --json` runs the sequence under one lock with a new handle. It never accepts `--run`. `cleanupPreview` records the ordered resource kinds before deletion. `cleanupOrder` describes what is left afterward. Check `verification` and `cleanup` separately: a failed verification still fails the command even if cleanup succeeds. A cleanup failure returns exit 3 and leaves the handle for investigation. The ordinary `fixture` command uses only synthetic data.

`plan` writes nothing. `prepare` generates a random handle and tenant. Each run has a private lock and a versioned snapshot under `~/.local/state/appweval/fixtures`. The snapshot is both the synthetic store and its allocation journal. Each step flushes and renames a replacement snapshot under the run lock. Different runs can proceed concurrently. The read-only policy is built in and never appears in the deletion set.

## Verify a consumer fixture receipt

Use `operator verify-fixture` to check the rows produced by an existing workflow without installing a new adapter. The consumer owns the data, business assertions and cleanup. It never needs the operator's CLI home. Run appweval separately in a trusted environment. Use only dedicated synthetic data and a project where the operator is approved to read the named tables.

In the [private operator policy](target-policy.md#development-configuration-selection), add these fields under the approved project, alongside `endpoint` and `organization`. Keep any other required permissions. Each table must also appear under `database.tables` with its exact table grants. The example requires no table grants, row security enabled and an owner-only read permission per row.

```yaml
operations: [preflight, fixture-read]
database:
  id: sandbox
  tables: {records: []}
fixtureRead:
  tenant: isolated
  tables:
    records:
      runField: batch
      ownerField: author
      tenantField: space
      permissions: ['read("user:{owner}")']
```

Map the three distinct fields to your table's string columns. `permissions` is the exact row grant set, with optional literal `{owner}` substitution. For multiple tables, add one entry per table to both maps. No field names or permissions come from the receipt.

Have the workflow emit a private, untracked JSON file such as `run.json` relative to the consumer YAML. Use a unique run ID. The owner is the synthetic application actor, not the CLI operator. Include all expected row IDs for each configured fixture table, with at least one per table. Limits: 16 tables, 64 rows total, 36 characters per identifier and 64 KiB per receipt. Do not include secrets, business fields or arbitrary commands.

```json
{
  "version": 1, "project": "example", "database": "sandbox",
  "tenant": "isolated", "owner": "synthetic-user", "run": "run-42",
  "rows": {"records": ["row-1", "row-2"]}
}
```

```sh
appweval operator verify-fixture --config "$CONFIG" --actor "$ACTOR" --receipt run.json --expect present
# Stop writers and use the existing consumer cleanup workflow.
appweval operator verify-fixture --config "$CONFIG" --actor "$ACTOR" --receipt run.json --expect absent
```

Keep the same receipt and policy for both checks. Compare the `receiptSha256` values. Each invocation verifies CLI identity and resource configuration, then scans each table by run and independently by exact IDs. The first scan finds unreported rows; the second catches changed run tags. `present` requires both scans to match the expected IDs, scope, grants, sequence and update time. `absent` requires both scans to be empty. Nonzero exit means verification failed or was blocked. Reports omit row data and actor IDs.

These reads are not an atomic snapshot. They do not prove who created the rows, detect unrelated untagged writes, stop workers or authorize deletion. They check only the named row inventory, not account or storage cleanup.

## Appwrite CLI contract (offline)

`bash test/appwrite_cli.sh` compiles `test/appwrite_fixture.dart` and runs the shared `fixtureCommand` parser with an Appwrite CLI adapter against a loopback HTTP fake. The sandbox runner targets only the test peer. It shares the bounded lifecycle with the supervised Task board adapter. A second project with a different organization uses the same login for identity checks only. Each command starts a fresh process. All share a disposable CLI home, an empty working directory outside the checkout and a separate fixture journal. No host profile is mounted.

The test drives `appwrite login --endpoint …` through a private terminal using dummy credentials. The fixture runner discards inherited environment selectors and passes the same absolute development `--config-file` to every CLI call. The fake development and production bases reference a shared resource array. The sandbox-only `fixture preflight` checks identity and table grants without mutation. The normal executable never invokes this runner. CLI 28.19.0 did not authenticate with `APPWRITE_API_KEY` alone. `whoami --raw` supplies the endpoint but not the actor ID; the adapter also checks `account get --raw` for `$id` and `project get --raw` for `$id` and `teamId`. A mismatch blocks row access, including cleanup. A fresh login uses admin mode for TablesDB, not guest permissions. Keep responses and logout messages private: even logout prints the account email. The test signs out of the disposable profile and checks that the next command cannot authenticate.

A separate operator-authorized CLI run verified one task on the real Todo project. It did not use the automated runner or establish least privilege or cross-guest isolation. Do not use a personal session or put a key in command arguments.

The adapter checks active account status and the enabled database, then assigns a fresh synthetic owner to each incomplete task. It records intent before creation, then confirms both server timestamps and the server sequence (a decimal string in CLI 28.19), exact row ID, permissions, scope and data. An unacknowledged create stays pending and cannot be repeated or deleted. `tablesdb create-row`, `get-row` and `list-rows` use `--raw` to retain false values and empty lists. Cleanup compares a run-and-owner query with a separate row-ID query, then rereads the exact task before a single targeted delete. It repeats the full inventory after rechecking the target, before marking the journal clean. If a delete returns an error but independent reads confirm absence, the report distinguishes `deleteAcknowledged: false` from `cleanup: verified`. Residue or ambiguous ownership blocks success. Before creation and cleanup, both tables must be enabled with row security. Only `tasks` may have a table grant, exactly `create("users")`. The task row must grant read, update and delete only to its synthetic owner. Check receipts by run and owner and separately by task ID. An incomplete task should have no receipt: unexpected or late receipts block success and are never deleted by this adapter. These checks cannot fence a real worker or establish guest authorization.

### Multi-resource recovery on the loopback peer

`bash test/appwrite_cli.sh` also exercises a borrowed team and worker, a passwordless synthetic actor, a confirmed membership, a primary row and three dependent rows. The test-only adapter in `test/fixture_resources.dart` uses CLI Users, Teams, TablesDB and Functions commands. It cannot create or delete the borrowed team or worker. Neither the normal executable nor the supervised operator exposes this adapter.

`lib/src/fixture_resources.dart` journals a confirmed prefix in dependency order. Before a write it checks the target, prerequisites and inventory, including resources expected to be absent. The adapter validates each resource and returns an identity stamp. The version 3 journal stores digests scoped to the handle, resource kind and slot, not CLI responses. Older multi-resource sandbox journals cannot authorize mutations. A confirmed prefix can resume or retire. A crash between recording allocation intent and confirming the independent read leaves `allocating` quarantined: do not adopt, retry or delete that resource automatically.

The sandbox requests two items per page, ordered by ascending ID. It follows the last ID even after a short page and requires an empty final page and a consistent total. The dependent inventories by run, primary link and exact IDs must agree. Each mutation starts with a fresh scan, never a cursor pointing at a deleted row.

Preflight and each full inventory check the dedicated fake worker's deployment, logging and visible executions. The sandbox accepts at most 32 executions, all completed on that deployment. Waiting, processing, unknown or failed executions block progress. This observation cannot establish a live queue fence: work could start after the check or be absent from execution history.

The loopback worker accepts a dependent write only if the matching primary exists and `workerOpen` is true at commit time. The fake serializes that check and write with gate closure. The worker cannot reopen the gate. No live schema or worker implements this contract through appweval.

A preview reports `wouldCloseWorkerGate` without writing. Before the first delete, cleanup records `fencing`, sets the primary gate to false and checks the entire inventory again. A refused close or a changed resource blocks deletion. After a lost acknowledgement or interruption, recovery checks the gate before deciding whether to close it. A confirmed close is never replayed. Once deletion starts, any reopened gate blocks recovery. A partial run with no primary needs no gate update.

Retirement proceeds dependent rows in reverse slot order → primary → membership → actor. A `deleting` intent allows only the last confirmed resource to be missing. A preview skips that missing resource without changing the journal. Applying cleanup reconciles its absence before continuing. A reappearing dependent blocks further deletion. Two final inventories must find no owned resources. This bounded fake does not test live session expiry, atomic worker fencing in Appwrite, concurrent remote writers or paginated pilot inventories. A live adapter needs a reviewed worker-side guarantee. A separate read followed by a write is insufficient.

### Session handoff during multi-resource cleanup

The sandbox injects a session on a prepared actor. The adapter requires a separate simulated client receipt matching the actor ID, creation time and exact session ID. A missing or mismatched receipt, multiple sessions or a session after gate closure blocks cleanup. A dry run reports `wouldRevokeSession` without disclosing the ID. After recording `fencing` intent, the adapter revokes the confirmed session and checks absence before closing the worker gate. Recovery repeats inventory, not a completed revocation. The account is deleted last, after another identity and session check.

This test uses a trusted sandbox receipt, not a live credential or login flow. Session polling cannot prevent a new login between requests. Live integration still needs a way to prevent new sessions and drain in-flight writes.

### Cross-team read controls

The loopback peer assigns the two overlapping actors to separate synthetic teams in addition to their shared worker team. A separate HTTP client sends only a project ID and an in-memory session secret as Appwrite headers. Each actor reads its own team's marker (200) and receives no row from the other team (403). An unconfirmed membership also returns 403. A session ID alone or a revoked secret returns 401. The test checks that the other actor retains access after the first revocation. These are expectations implemented by the fake, not evidence of Appwrite Server or pilot permissions.

### Offline actor rehearsal

Run `python3 -IB test/actor_rehearsal.py` for an in-memory registration, login and teardown. The simulated client generates a fresh synthetic identity and password per run. It checks the account before login and matches the sole session before use. At 60 seconds it refuses use but still retires the session. The deadline is a client rule, not server expiry. Unknown sessions, incomplete inventories and identity drift stop cleanup. No password goes through CLI arguments, files or environment variables.

`bash test/appwrite_cli.sh` also wires this model to the installed CLI inside Bubblewrap. Registration and login stay simulated. The CLI reads account and session inventories, revokes the exact session and checks absence before deleting the account and checking again. The rehearsal interrupts cleanup immediately before and after both deletes, then resumes from a serialized in-memory checkpoint containing only the actor ID, account digest, session ID and phase. Recovery checks fresh inventories before acting. Missing accounts are acceptable only after account deletion intent. A late session or replaced account blocks deletion. Replaying `clean` checks absence without mutation.

The same suite also kills `test/actor_worker.py` with SIGKILL after each of three checkpoint replacements and after each CLI deletion, before the worker receives confirmation. Each restart receives only the expected actor ID and reads the private checkpoint on sandbox tmpfs. The parent keeps the loopback peer and CLI alive. This proves recovery from worker death during retirement, not from a host reboot, loss of the sandbox, interruption before handoff, or a live authorization failure.

### Short-lived actor probe

`bash test/appwrite_cli.sh` sends a dummy `users create-token` request with a 60-second expiry to the loopback peer. Appwrite CLI 28.19.0 did not return the fake secret in `--raw` output. Do not depend on that output for login or assume the CLI redacts every secret. A separate `users list-sessions` → `users delete-session` → `users list-sessions` probe verifies the wire commands and preserves an unrelated fake session. It does not create a real client session, prove expiration or authorize live revocation. See the [pilot review](pilots.md#phase-4-fixture-review).

## Supervised Todo operations

Use a trusted build, a reviewed config in a trusted worktree and a private interactive terminal. First register the target in the [private operator policy](target-policy.md#development-configuration-selection). Use `preflight` for configuration reads. Only grant `fixtures` for separately approved task operations. If multiple endpoints are configured, add `--project appweval-todo` to login and logout. The Linux prototype finds Appwrite CLI in system or mise Node installations and verifies the native executable digest and version (28.19.0). It runs no Node shim. One active account at the approved endpoint serves all approved projects under `~/.local/state/appweval/cli-<endpoint digest>`. It never imports old project profiles or your ordinary login. Log out before switching accounts. Each operation holds the shared session lock and checks the expected actor and project before resource access. Login and logout send the terminal directly to the CLI. Never capture or share the prompts or credentials. Use an approved account with only the required test access. Console login alone does not prove least privilege.

```bash
cli=.dart_tool/appweval
"$cli" login
# Set ACTOR to the independently confirmed Appwrite console account ID.
target=(--actor "${ACTOR:?expected account ID}" --config examples/task-board.yaml)
"$cli" operator preflight "${target[@]}"
"$cli" operator pending "${target[@]}"
```

`preflight` is read-only. Check the active account, Test Org, project, database, both table policies and reviewed deployment of `todo-completion` before proceeding. A changed worker requires review, not an automatic update. `pending` reads only local journals for the supplied actor. An expired login requires `appweval login` again. The same login works for `operator preflight --actor "$ACTOR" --config examples/rfg.yaml` if the private policy permits preflight there and the account can read `appweval-rfg`. That check does not authorize fixture operations.

Only with explicit approval to **create and delete one incomplete task**:

```bash
"$cli" operator cycle "${target[@]}" --approve create-and-delete
```

This does not complete the task, invoke a function, deploy, or create a user. The worker listens for updates only. The command rechecks context, journals intent and confirmed ownership, previews cleanup, deletes the exact row and checks for residue twice. It does not remove receipts. A failed or interrupted cycle may require recovery. Use the returned fixture handle with the same operator and target:

```bash
"$cli" operator cleanup "${target[@]}" --run "$handle"  # preview
"$cli" operator cleanup "${target[@]}" --run "$handle" --approve delete
"$cli" operator verify-clean "${target[@]}" --run "$handle"
"$cli" logout
```

If the process stopped before printing a handle, use `operator pending` with the same actor and config. Preview each relevant handle separately. A preview with `remaining: 0` means the row was absent at inspection, not that the journal is clean. `cleaning` means a delete may have been sent. `checking` means the first absence check was committed. From `checking`, applying cleanup only repeats verification. Even a matching row that reappears blocks recovery rather than authorizing another delete. Only `cleanup: verified` confirms completion.

Do not delete unconfirmed allocations or guess handles. The `supervised` report's `liveAllowed: false` refers to unattended access, not the explicitly approved action. This is not an unattended live profile or a general worker fence.

## Recovery

- Lost the handle? `fixture pending` lists incomplete or unverified handles for this home. Use `fixture describe --run "$id"` to see the phase, remaining count, outstanding jobs and planned order. This is local state, not proof of remote ownership.
- Interrupted during preparation? `fixture prepare --run "$id"` resumes the committed prefix or verifies an already prepared run. It does not silently repair incorrect roles, membership, policy or derived counts. Failed prerequisites block verification (exit 2).
- To retire a partial or ready fixture, preview with `cleanup --run "$id" --dry-run`, then explicitly use `--apply`. Preview and cleanup refuse outstanding jobs, incomplete ready snapshots and changes to ownership, role, membership, policy or derived values. Applying cleanup fences further preparation. It removes the receipt, task, membership, actor and marker in that order. There are at most five records; no collection scan or pagination is involved.
- Interrupted during cleanup? Retry the same `--apply` operation. A completed run retains a small empty journal and lock so repeated cleanup can verify the result. `fixture verify-clean` checks the persisted terminal state, not just the process exit. An unverified required cleanup returns exit 3 and `cleanup: unresolved`. Do not treat a blocked or corrupt journal as clean. Inspect it privately rather than guessing IDs or removing another run's files.

Run `dart test/fixtures.dart .dart_tool/appweval` after compiling. The test uses a disposable home and interrupts child processes after committed steps. It also checks concurrent runs, ownership mismatches, blocked jobs, failed writes and idempotent retries. It does not exercise live authorization, real queues, remote crash windows or pilot cleanup.
