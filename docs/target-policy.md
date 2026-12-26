# Appwrite test targets

No root access, system service or rebuild is needed to register a development target. Use a trusted appweval build and a private user policy. The offline Task board link check is a compatibility check only.

## Task board only

From the appweval checkout root:

```sh
.dart_tool/appweval fixture preflight --todo --json
.dart_tool/appweval doctor --worktree . --config examples/task-board.yaml --check-policy appweval-todo --json
```

Both check `examples/task_board/appwrite.config.json` against project `appweval-todo` and endpoint `https://appw.appexpanse.space/v1`. `doctor` resolves the link under the selected worktree. Missing, malformed, oversized, symlinked or mismatched links block the check. Neither command logs in, contacts Appwrite, inspects saved sessions or changes data.

`policy: valid configuration only` means the link matches. `runtimeProof: not verified` and `liveAllowed: false` are expected on preflight. The settings file does not prove which account, organization, database or function is active. `fixture cycle` remains synthetic.

## Development configuration selection

**Migration:** supervised commands no longer fall back to a compiled allowlist. Create `~/.local/state/appweval` privately (mode `0700`) and write `targets.yaml` there (mode `0600`) as the operator. Use a trusted HOME outside worktrees. Links, shared files, unknown fields and duplicate IDs are refused. Do not store credentials here or install a policy from a candidate checkout. Ordinary offline tests need no registry.

Start with independently verified IDs for a dedicated test project. Quote numeric IDs. For example:

```yaml
version: 1
targets:
  inventory-demo:
    endpoint: https://sandbox.example.invalid/v1
    organization: test-organization
    operations: [identity, preflight]
```

Each key under `targets` is a unique project ID. Use an exact HTTPS `/v1` endpoint. `identity` permits authenticated doctor and identity checks during reviewed schema planning. `preflight` permits identity and configured resource reads. Add `fixture-read` alongside `preflight` and a private `fixtureRead` mapping to [verify consumer row receipts](fixtures.md#verify-a-consumer-fixture-receipt). This grants supervised inventory reads on the configured tables, not fixture creation or deletion. New targets cannot request mutations. `fixtures` is only available for the existing pinned task adapter, including pending inventory and recovery. `schema-apply` is only available for the separately approved pinned schema workflow. Both retain their existing command approvals, target pins and journal safeguards. Do not grant these permissions for discovery. Existing login homes and journal locations are unchanged.

`operator check --config FILE` compares the policy, project YAML and native Appwrite link without calling the CLI or reading a session. It does not prove authentication or resource access. The next command rereads the policy. `login --project ID` and `logout --project ID` select the approved endpoint, not a separate account per project. Omit `--project` only when all records use one endpoint. Finish authorized recovery and log out before removing the last entry for an endpoint. Removing an entry blocks future operations, not an already running command, and does not revoke server sessions.

For additional read-only `operator preflight` checks, supply `database` and/or `functions` in the private record as in [the full example](../examples/targets.example.yaml). The verifier checks an enabled database, named tables with row security and exact grants, and named enabled functions with exact runtime, deployment ID, callers, events and scopes. An empty grant set means no grants. Omitted resources are not inspected. This checks configuration, not the behavior of running code. Neither these requirements nor a default link selects a mutation adapter. Schema planning requires a separate pinned catalog. The existing task adapter remains bound to its original target and journal namespace.

The optional `appwrite` entry in toolkit YAML selects an existing native base **relative to that YAML file**, even when package checks use a separate `--worktree`:

```yaml
appwrite:
  project: inventory-demo
  config: appwrite/dev.config.json
```

For `doctor --authenticated --actor ID` or `operator preflight --config FILE --actor ID`, appweval checks this selection against the approved endpoint and project, then checks the active account and effective project organization with the isolated CLI. The RFG example selects dedicated project `appweval-rfg` in Test Org (`6b1d10420007fd2720f0`). The dedicated schema is complete. Do not rerun the empty-database apply command. The 20-table catalog describes active application tables; the runner's `legacy` label does not mean those tables are obsolete or deprecated. Project identity preflight is not schema or fixture authorization. An identity-only record does not attest to the running client or function. Existing `rfg-dev` belongs to a different organization and is inaccessible to this operator; do not target it. Task board preflight also checks its database, grants and worker. No School Report project is approved. Default discovery only parses the YAML and does not consult a session.

Use [Appwrite multi-file configuration](https://appwrite.io/docs/tooling/command-line/installation#multi-file-configuration). A project can keep separate base files such as `appwrite/dev.config.json` and `appwrite/prod.config.json` and reference shared database, function and storage definitions from both. Only the development base is eligible for evaluation. Todo can keep its existing single file. No project migration is required.

`fixture preflight --todo --appwrite-config appwrite/dev.config.json` selects an existing development base relative to the current directory. Omit the option for the Task board default. The offline check accepts Appwrite `includes` such as `{"functions":"./shared/functions.json"}` relative to the base. Each resource file must contain an array of objects. Files are limited to 1 MiB each. Symlinks, parent segments, legacy `appwrite.json`, repeated references, inline/include conflicts and environment overrides in the base are rejected. The check does not follow source paths inside resources. Do not search parent directories, merge the two bases, rewrite a tracked file or switch the active CLI project. If a legacy workflow needs `jq`, generate a private temporary config from reviewed inputs and apply the same checks. Do not fall back to it automatically.

Pass the same absolute `--config-file` path to every project-scoped Appwrite CLI command, including verification and cleanup. Clear conflicting environment selectors. Match the selected endpoint and project ID against the trusted allowlist before network access, then verify the authenticated endpoint, actor, effective project and organization with the CLI. Block on ambiguity, changes or mismatches. A filename containing `dev` is not authorization. If authentication expires, ask the operator to run `appwrite login` again.

**Supervised command coverage:** `bash test/appwrite_cli.sh` runs the compiled `appweval` with the pinned native CLI and a temporary private registry. Two HTTPS ports use different dummy sessions. Two projects on the first port share one login; the third needs a separate login. The test refuses ambiguous login, checks organization before resource access, rejects changed grants and verifies project removal without another request. Logging out of one endpoint leaves the other usable. Only the sandbox trusts the temporary certificate. No live server or host account participates.

**Fixture harness coverage:** Appwrite CLI 28.19.0 selected the synthetic development project despite conflicting ambient selectors. The production decoy was refused before a request, and both bases and the shared resource file stayed unchanged. A server-side 401 on account lookup blocked preparation and cleanup. These tests use a disposable login, not a developer profile.

## Operator account selection

Optionally add `operatorActor: 'ACCOUNT_ID'` beside `organization` in a project's private `targets.yaml` entry. Use the independently reviewed Appwrite Console account ID, not an application user, organization ID, email, password or API key. Quote numeric IDs. The setting is per project even when projects share a CLI login.

For `operator preflight`, `operator verify-fixture` and `doctor --authenticated`:

- With a saved ID, omit `--actor` in a private terminal. Choose `r` to reuse it, `n` to enter another ID without echo for this run only, or `c` to cancel. Empty input cancels. The prompt does not display the ID.
- Without a terminal, explicitly choose `--actor @saved` or `--actor ACCOUNT_ID`. A missing or invalid saved ID never falls back to the active session. An explicit ID takes precedence without changing the file.
- The selected ID is an expectation. A mismatch stops the check, not a request to switch logins. Change the private file yourself to replace the saved ID permanently.

`operator check`, ordinary `doctor` and `schema-plan` without `--actor` stay offline. For an authenticated schema plan, `--actor @saved` is explicit. Write and recovery commands still require an explicit account ID and all existing approvals.

## Supervised live work

1. Obtain approval for the operation. Use the existing Appwrite CLI and `appwrite login`. Keep the login outside the checkout and credentials out of arguments, application code, logs and evidence. Never pass a developer session to candidate code.
2. Use a private working directory and select the allowlisted endpoint and project explicitly. Ignore conflicting ambient selectors. Check `whoami`, `account get` and `project get` against the expected operator, project and Test Org (`6b1d10420007fd2720f0`). Keep raw responses private.
3. Verify the enabled `todo` database, table grants and row security. For completion tests, verify the [worker](../examples/task_board/completion/README.md), active deployment and execution result. Console reads do not prove guest access. Stop on missing or inconsistent identity or permissions.
4. Use a fresh run ID. Record allocations privately, verify exact ownership and preview cleanup. Wait for outstanding work, retire receipts before tasks and accounts, and independently check absence. Report uncertain residue rather than retrying blindly. Never use labels alone to authorize deletion.

Deployment, provisioning and destructive operations require explicit approval. None are side effects of discovery or verification. Automated live writes are not enabled by this change.

## Structural schema planning

From a trusted appweval checkout, supply the root of a separate RFG checkout. No consumer dependencies, migration modules or credentials are needed to generate the proposal:

```bash
.dart_tool/appweval operator schema-plan --config examples/rfg.yaml \
  --source "$RFG_CHECKOUT" | jq '.schema | {database, counts, applyEnabled}'
```

Without `jq`, the JSON includes `schema.stages`: ordered CLI 28.19.0 argument arrays, not shell scripts. The plan reads only `api_config/dev_app_schema/legacy_app_tables.structural.json` from the source tree. Its exact digest is pinned to the catalog at RFG `4fbe4d5`. Changes require review. The trusted project link selects `appweval-rfg`, database `6468a7756a8261eb8f57`, not the old migration target. Never run the CLI 12 session-copy helper.

The plan uses `databases` to match the consumer API. It proposes private collections with document security, then scalar attributes, parent relationships and indexes. Appwrite generates inverse attributes. Repeated values use individual flags. `schema-plan` never invokes the proposed operations. Adding `--actor ID` checks project identity only through the shared isolated login; it does not inventory the database. `schema-plan` does not accept `--approve`.

A separate, supervised apply command is available only with the exact approval token:

```bash
.dart_tool/appweval operator schema-apply --config examples/rfg.yaml \
  --source "$RFG_CHECKOUT" --actor "$ACTOR" --approve apply-schema
```

This is a schema-only path, not a fixture, verify or deployment side effect. It rechecks the exact CLI actor, project and organization, then requires the pinned database ID to be enabled and its collection inventory to be empty with consistent totals before the first DDL request. It creates all collections, scalar attributes, parent relationship sides and indexes in that order, with bounded readiness checks and final collection/attribute/index readback including generated inverses and empty collection grants. Before the first mutation it writes a sanitized private journal outside the checkout and updates it before/after acknowledgements. Any failed or ambiguous mutation/readback stops with unresolved exit 3; every existing journal refuses rerun. There is no automatic retry, delete, cleanup or resume. Operators must reconcile a journal manually.

**Live schema verified.** After the interruption at `numericId`, a separately approved `--approve continue-after-numericId` checked the exact journal, 20 private collections, 63 available scalar definitions and absence of later resources. It skipped those 83 creates and completed the remaining 69. Independent reads verified 90 scalars, 13 parent and four generated child relationships, and 29 indexes. The complete journal blocks both paths. The pinned 20-table plan passed the isolated CLI request test. That test substitutes a fake project link and does not establish server compatibility. On RFG branch `appweval/isolated-rfg` at `7dfb55f`, use `--dart-define=RFG_APPWEVAL=true` for the dedicated target. `RFG_DEV` alone selects `rfg-dev/care-app-test`; no flags selects production. The initial disabled `appweval-awr` build was superseded by an activated deployment during the supervised attendance pilot. The last recorded `appweval-main` state was an undeployed placeholder. Neither historical status nor a [consumer target check](execution.md#check-the-app-target-before-an-action) establishes current deployment or function environment alignment. An explicit command and approval token do not prove target isolation. Do not replay the proposal as a migration or apply without independently reviewing the exact real plan and target. Never run the CLI 12 session-copy helper.

## Pilot fixture preflight

`fixture preflight` without `--todo` remains blocked. RFG has an approved project link for identity checks and a separate supervised schema-only apply path, but no fixture adapter. Schema verification does not prove the consumer runtime target. School Report has no approved project link. Do not use a production link, an arbitrary project override or RFG's legacy manifest as a substitute. The synthetic identity and expiry tests do not require an operator YAML file.
