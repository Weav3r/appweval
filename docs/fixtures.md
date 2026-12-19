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

`fixture cycle --json` runs the sequence under one lock with a new handle. It never accepts `--run`. Check `verification` and `cleanup` separately: a failed verification still fails the command even if cleanup succeeds. A cleanup failure returns exit 3 and leaves the handle for investigation. The normal executable uses only synthetic data.

`plan` writes nothing. `prepare` generates a random handle and tenant. Each run has a private lock and a versioned snapshot under `~/.local/state/appweval/fixtures`. The snapshot is both the synthetic store and its allocation journal. Each step flushes and renames a replacement snapshot under the run lock. Different runs can proceed concurrently. The read-only policy is built in and never appears in the deletion set.

## Appwrite CLI contract (offline)

`bash test/appwrite_cli.sh` compiles `test/appwrite_fixture.dart` and runs the shared `fixtureCommand` parser with an Appwrite CLI adapter against a loopback HTTP fake. The normal executable still selects the synthetic store. Only the sandbox test injects the process runner. Each command starts a fresh process. All share a disposable CLI home, an empty working directory outside the checkout and a separate fixture journal. No host profile is mounted.

The test drives `appwrite login --endpoint …` through a private terminal using dummy credentials. The fixture runner discards inherited environment selectors and passes the same absolute development `--config-file` to every CLI call. The fake development and production bases reference a shared resource array. The sandbox-only `fixture preflight` checks identity and table grants without mutation. The normal executable never invokes this runner. CLI 28.19.0 did not authenticate with `APPWRITE_API_KEY` alone. `whoami --raw` supplies the endpoint but not the actor ID; the adapter also checks `account get --raw` for `$id` and `project get --raw` for `$id` and `teamId`. A mismatch blocks row access, including cleanup. A fresh login uses admin mode for TablesDB, not guest permissions. Keep responses and logout messages private: even logout prints the account email. The test signs out of the disposable profile and checks that the next command cannot authenticate.

A separate operator-authorized CLI run verified one task on the real Todo project. It did not use the automated runner or establish least privilege or cross-guest isolation. Do not use a personal session or put a key in command arguments.

The adapter checks active account status and the enabled database, then assigns a fresh synthetic owner to each incomplete task. It records intent before creation, then confirms both server timestamps and the server sequence (a decimal string in CLI 28.19), exact row ID, permissions, scope and data. An unacknowledged create stays pending and cannot be repeated or deleted. `tablesdb create-row`, `get-row` and `list-rows` use `--raw` to retain false values and empty lists. Cleanup compares a run-and-owner query with a separate row-ID query, then rereads the exact task before a single targeted delete. It repeats the full inventory after rechecking the target, before marking the journal clean. If a delete returns an error but independent reads confirm absence, the report distinguishes `deleteAcknowledged: false` from `cleanup: verified`. Residue or ambiguous ownership blocks success. Before creation and cleanup, both tables must be enabled with row security. Only `tasks` may have a table grant, exactly `create("users")`. The task row must grant read, update and delete only to its synthetic owner. Check receipts by run and owner and separately by task ID. An incomplete task should have no receipt: unexpected or late receipts block success and are never deleted by this adapter. These checks cannot fence a real worker or establish guest authorization.

The [live adapter is pending](../IMPLEMENTATION_PLAN.md#phase-4-fixtures-and-scoped-cleanup). It must reuse the project’s existing CLI workflow, preserve the ownership and job checks below, and keep deployment separate from verification.

## Recovery

- Lost the handle? `fixture pending` lists incomplete or unverified handles for this home. Use `fixture describe --run "$id"` to see the phase, remaining count, outstanding jobs and planned order. This is local state, not proof of remote ownership.
- Interrupted during preparation? `fixture prepare --run "$id"` resumes the committed prefix or verifies an already prepared run. It does not silently repair incorrect roles, membership, policy or derived counts. Failed prerequisites block verification (exit 2).
- To retire a partial or ready fixture, preview with `cleanup --run "$id" --dry-run`, then explicitly use `--apply`. Cleanup refuses outstanding jobs, checks every row's kind, tenant and owner, and fences further preparation. It removes the receipt, task, membership, actor and marker in that order. There are at most five records; no collection scan or pagination is involved.
- Interrupted during cleanup? Retry the same `--apply` operation. A completed run retains a small empty journal and lock so repeated cleanup can verify the result. `fixture verify-clean` checks the persisted terminal state, not just the process exit. An unverified required cleanup returns exit 3 and `cleanup: unresolved`. Do not treat a blocked or corrupt journal as clean. Inspect it privately rather than guessing IDs or removing another run's files.

Run `dart test/fixtures.dart .dart_tool/appweval` after compiling. The test uses a disposable home and interrupts child processes after committed steps. It also checks concurrent runs, ownership mismatches, blocked jobs, failed writes and idempotent retries. It does not exercise live authorization, real queues, remote crash windows or pilot cleanup.
