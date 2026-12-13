# Local synthetic fixtures

`fixture preflight` is a separate [offline check of pilot policies](target-policy.md#pilot-fixture-preflight). It neither creates fixtures nor authorizes access. The remaining `fixture` and `cleanup` commands exercise the lifecycle against a private JSON store. They do not seed Task board, School Report, RFG or Appwrite. There are no logins, external IDs, project paths or network calls. The actor and membership are synthetic records, not sessions.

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

`plan` writes nothing. `prepare` generates a random handle and tenant. Each run has a private lock and a versioned snapshot under `~/.local/state/appweval/fixtures`. The snapshot is both the synthetic store and its allocation journal. Each step flushes and renames a replacement snapshot under the run lock. Different runs can proceed concurrently. The read-only policy is built in and never appears in the deletion set.

## Appwrite CLI contract (offline)

`bash test/appwrite_cli.sh` runs the installed npm CLI against a loopback HTTP fake, not the JSON store. The sandbox has an empty home and working directory. Its `client` configuration uses a public dummy marker, never a real key. `tablesdb create-row`, `get-row` and `list-rows` use `--raw` to retain false values and empty lists. Queries filter on both run and owner. Only the known row ID goes to `delete-row`; the test rereads the filtered list even when the delete exits nonzero. A failed acknowledgement is not proof that repeating a mutation is safe.

The [live adapter is pending](../IMPLEMENTATION_PLAN.md#phase-4-fixtures-and-scoped-cleanup). It must reuse the project’s existing CLI workflow, preserve the ownership and job checks below, and keep deployment separate from verification.

## Recovery

- Lost the handle? `fixture pending` lists incomplete or unverified handles for this home. Use `fixture describe --run "$id"` to see the phase, remaining count, outstanding jobs and planned order. This is local state, not proof of remote ownership.
- Interrupted during preparation? `fixture prepare --run "$id"` resumes the committed prefix or verifies an already prepared run. It does not silently repair incorrect roles, membership, policy or derived counts. Failed prerequisites block verification (exit 2).
- To retire a partial or ready fixture, preview with `cleanup --run "$id" --dry-run`, then explicitly use `--apply`. Cleanup refuses outstanding jobs, checks every row's kind, tenant and owner, and fences further preparation. It removes the receipt, task, membership, actor and marker in that order. There are at most five records; no collection scan or pagination is involved.
- Interrupted during cleanup? Retry the same `--apply` operation. A completed run retains a small empty journal and lock so repeated cleanup can verify the result. `fixture verify-clean` checks the persisted terminal state, not just the process exit. An unverified required cleanup returns exit 3 and `cleanup: unresolved`. Do not treat a blocked or corrupt journal as clean. Inspect it privately rather than guessing IDs or removing another run's files.

Run `dart test/fixtures.dart .dart_tool/appweval` after compiling. The test uses a disposable home and interrupts child processes after committed steps. It also checks concurrent runs, ownership mismatches, blocked jobs, failed writes and idempotent retries. It does not exercise live authorization, real queues, remote crash windows or pilot cleanup.
