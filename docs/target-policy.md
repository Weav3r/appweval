# Appwrite test targets

No root access, system policy file or additional service is required. Use a trusted appweval build. Its allowlist in `lib/src/target_policy.dart` sets the project ID, endpoint and location of the CLI project link. Editing an app's settings cannot expand that list.

## Task board only

From the appweval checkout root:

```sh
.dart_tool/appweval fixture preflight --todo --json
.dart_tool/appweval doctor --worktree . --config examples/task-board.yaml --check-policy appweval-todo --json
```

Both check `examples/task_board/appwrite.config.json` against project `appweval-todo` and endpoint `https://appw.appexpanse.space/v1`. `doctor` resolves the link under the selected worktree. Missing, malformed, oversized, symlinked or mismatched links block the check. Neither command logs in, contacts Appwrite, inspects saved sessions or changes data.

`policy: valid configuration only` means the link matches. `runtimeProof: not verified` and `liveAllowed: false` are expected on preflight. The settings file does not prove which account, organization, database or function is active. `fixture cycle` remains synthetic.

## Supervised live work

1. Obtain approval for the operation. Use the existing Appwrite CLI and `appwrite login`. Keep the login outside the checkout and credentials out of arguments, application code, logs and evidence. Never pass a developer session to candidate code.
2. Use a private working directory and select the allowlisted endpoint and project explicitly. Ignore conflicting ambient selectors. Check `whoami`, `account get` and `project get` against the expected operator, project and Test Org (`6b1d10420007fd2720f0`). Keep raw responses private.
3. Verify the enabled `todo` database, table grants and row security. For completion tests, verify the [worker](../examples/task_board/completion/README.md), active deployment and execution result. Console reads do not prove guest access. Stop on missing or inconsistent identity or permissions.
4. Use a fresh run ID. Record allocations privately, verify exact ownership and preview cleanup. Wait for outstanding work, retire receipts before tasks and accounts, and independently check absence. Report uncertain residue rather than retrying blindly. Never use labels alone to authorize deletion.

Deployment, provisioning and destructive operations require explicit approval. None are side effects of discovery or verification. Automated live writes are not enabled by this change.

## Pilot fixture preflight

`fixture preflight` without `--todo` remains blocked. School Report and RFG do not yet have approved project links in the allowlist. Do not use a production link, an arbitrary project override or RFG's legacy manifest as a substitute. The synthetic identity and expiry tests do not require an operator YAML file.
