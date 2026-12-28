# appweval

Offline test planning and execution for Flutter and Appwrite worktrees. `doctor` checks prerequisites. `plan` previews the checks. `verify` runs them in a Linux Bubblewrap sandbox and saves private JSON and Markdown evidence. Tests never use an Appwrite login. Supervised operations require explicit commands.

For a small runnable example, start with [Task board](examples/task_board/README.md). It has a Flutter client, an offline Dart backend and a native Linux test. It needs no Appwrite project.

For agents, see [first offline evaluation](docs/onboarding.md) and the [appweval skill](.agents/skills/appweval/SKILL.md). The guide includes a deliberate failure and a verified retry. These runs are exploratory. To evaluate two Git commits against the same operator-selected tests and fixtures, see [offline scoring](docs/scoring.md).

## Try it

Use Linux with `/usr/bin/git` (tested with Git 2.56), standalone Dart 3.10.8 and the locked toolkit dependencies. Run from appweval, not a consumer package. For the local prototype SDK, first run `export PATH="$PWD/.dart_tool/prototype/dart-sdk/bin:$PATH"` if present.

```sh
dart pub get --offline --enforce-lockfile  # requires a populated pub cache
dart bin/appweval.dart init --dry-run --project ../simple_school_report --json
dart bin/appweval.dart doctor --project ../simple_school_report \
  --config examples/school-report.yaml --link ../appw_functions/school_functions/phoenix \
  --appwlocal ../appwlocal --profile offline --json
dart bin/appweval.dart doctor --worktree ../rfg_app/.worktrees/care-note-read-reuse \
  --config examples/rfg.yaml --appwlocal ../appwlocal --json
```

Both commands print one JSON object. Exit 0 means dry-run succeeded or all required prerequisites passed. Inspect individual optional blockers. Exit 2 means blocked or invalid input; 3 means Git unavailable. See [configuration and limits](docs/discovery.md).

## Run focused tests

After restoring [Task board](examples/task_board/README.md), run from this repo:

```sh
dart bin/appweval.dart plan --changed --config examples/task-board.yaml
dart bin/appweval.dart verify --changed --config examples/task-board.yaml
dart bin/appweval.dart inspect --last --config examples/task-board.yaml
```

See [execution and evidence](docs/execution.md) for pilot commands, sandbox requirements, failure reproduction and retries.

## Run one offline evaluation

```bash
.dart_tool/appweval run board --config examples/task-board.yaml --trace
.dart_tool/appweval inspect --last --config examples/task-board.yaml
```

`run NAME` uses existing Flutter journey names. It checks all selected packages first, runs any `readinessSuites` in order, then launches the native Linux journey. The example runs the offline backend contracts before the UI. All results share one run ID, JSON journal and Markdown summary. A blocked preflight starts no tests. A failed prerequisite skips the remaining steps and never counts as a pass.

Use `journey list` to see the required suites and `--package NAME` to resolve an ambiguous journey. `journey run --scenario NAME` remains a focused UI check, not the full evaluation. See [evaluation configuration](docs/execution.md#offline-evaluation-sequence). Readiness tests do not start appwlocal, prove a running function is ready or connect to Appwrite.

## Run a Linux Flutter journey

From a configured Flutter checkout, list existing integration tests, then run one on a private headless Linux desktop:

```bash
appweval journey list --config project.yaml
appweval journey run --config project.yaml --scenario sign-in --timeout 180
appweval inspect --last --config project.yaml
appweval inspect --run RUN_ID --config project.yaml
```

Use the name from `journey list`. Add `--package NAME` for duplicate names. Omit `--config` when using `.appweval/config.yaml`. See [scenario aliases, prerequisites and isolation](docs/execution.md#linux-flutter-journeys). No operator login or live backend is needed. [Scenario checks](docs/execution.md#scenario-checks-and-teardown) let you declare roles and expected operations, set a deadline and require consumer-reported prerequisites, assertions and teardown. The optional [Flutter actions](docs/execution.md#optional-flutter-actions) add bounded waits, taps, text entry and scrolling to existing tests. A [fresh Dart reader](docs/execution.md#check-local-persistence-from-a-fresh-process) can check local storage independently of what the screen shows.

The optional [pre-action target check](docs/execution.md#check-the-app-target-before-an-action) compares active client destinations, actor and tenant without granting access. The [access example](docs/execution.md#expired-session-wrong-actor-and-denied-action) distinguishes session expiry, wrong accounts and denied writes using a synthetic HTTP peer. The [layout overflow and outage examples](docs/execution.md#layout-overflow-and-outage-controls) exercise narrow layouts, connection refusal and a single explicit retry in the sandbox.

For a scenario with a reviewed `_debug.dart` companion, use `appweval journey debug --scenario NAME` to [inspect and tap named widgets, check framework errors and hot reload](docs/tracing.md#interactive-linux-session). The [form example](docs/tracing.md#check-a-form-without-logging-its-contents) checks routes, semantics, preset synthetic input and screenshot eligibility. `detach` stops the private Linux app. A debug session is not a test result.

Add `--trace` to `journey run` for a [step and request timeline](docs/tracing.md). Use `inspect --run RUN_ID` to compare an earlier failure with a clean rerun.

The [debug function override](docs/execution.md#debug-only-function-override) tests a Flutter action against one synthetic JSON endpoint inside the sandbox. It does not expose the host or an appwlocal dashboard.

[Widget screenshots](docs/execution.md#opt-in-synthetic-widget-screenshots) are off by default. Use `--capture-synthetic NAME` only for a reviewed synthetic widget. A passing journey saves one private PNG.

## Discover Appwrite functions

**Core tenet:** If Flutter, Dart, Git, Appwrite CLI or appwlocal already provides the capability, appweval should consume it rather than reimplement it. See [decision 003](docs/decisions.md#003-reuse-existing-capabilities).

```bash
.dart_tool/appweval function list --worktree /absolute/path/to/project
# If several manifests are listed, select one relative to the Git root:
.dart_tool/appweval function list --worktree /absolute/path/to/project \
  --manifest appwrite/appwrite.config.json
```

Discovery uses Git to find tracked and non-ignored untracked `appwrite.config.json` and legacy `appwrite.json` files, including nested directories. It needs no appweval YAML, login or running dashboard. Missing or ambiguous manifests return exit 2. A valid manifest with no functions returns an empty list. The protected `api_config/appwrite.json` path is never opened. Legacy discovery does not change the stricter operator policy.

The selected manifest can supply `functions` inline or via a local `includes.functions` JSON array. Paths are relative to the manifest directory, entrypoints to the function directory. Linked paths, traversal and duplicate IDs are refused. The local inventory shows ID, name, runtime, path, source and declared entrypoint presence, and whether a build command exists. Keep this metadata private. Commands, variables and project settings are not printed. Missing source is reported, not repaired. Listing a function neither authorizes it nor proves it can run.

### Select functions by ID

```bash
.dart_tool/appweval plan --worktree /absolute/path/to/project \
  --manifest appwrite/appwrite.config.json --functions phoenix,pdf-worker
```

Use exact, case-sensitive `$id` values from `function list`, separated by commas without spaces. Omit `--manifest` if discovery finds one manifest. This is a standalone offline plan, not a test suite selection. It needs no YAML and cannot be combined with suite flags. The `plan` array preserves request order and gives each ID its own `blockers`. Unknown IDs, missing source directories or missing declared entrypoints block the plan (exit 2). Empty, malformed and duplicate IDs are refused. A pass does not establish runtime readiness or authorize execution.

### Match a dedicated appwlocal workspace

```bash
.dart_tool/appweval plan --worktree /absolute/path/to/project \
  --manifest appwrite/appwrite.config.json --functions phoenix,pdf-worker \
  --origin http://127.0.0.1:4173
```

Omit `--origin` to stay offline. With it, a successful local selection triggers two read-only requests to the specified dedicated loopback dashboard: `GET /api/state` and `GET /api/state?workspace=ID`. The only workspace must point to the manifest directory. Its ID, path and configured project ID must agree. Each requested function must match once by ID, source path and runtime. Other functions are ignored. If both manifest names exist in the directory, use the modern one, as appwlocal does.

`dashboardMatched` describes metadata only. The current API omits entrypoints, so those are checked on disk only. This does not verify the running build, credentials, endpoint, ownership or readiness. No workspace registration, function start or invocation occurs. A mismatch blocks the plan (2); an unavailable dashboard is an infrastructure error (3).

## Local function lifecycle

Use `--function ID` with `status`, `up`, `invoke` and `down` for a [reviewed local consumer export](docs/appwlocal.md#approved-local-consumer-functions). Read the isolation and approval requirements before starting. Only credential-free inline manifests and a narrow GET contract are supported. Ordinary plans and tests never start functions.

## Synthetic functions

`up`, `status`, `invoke` and `down` support two pinned examples on a dedicated appwlocal dashboard. See [setup, safety and smoke tests](docs/appwlocal.md). These commands are separate from sandboxed `verify`.

## Appwrite CLI and fixtures

Use the existing **Appwrite CLI** for resource deployment, fixtures, independent backend verification and cleanup. `appweval` orchestrates checks and evidence; appwlocal runs local functions. No Todo host package or custom service is needed. Deployment is a separate operator action, never part of `verify`. See the [CLI integration plan](IMPLEMENTATION_PLAN.md#appwrite-cli-is-the-backend-operations-tool).

Register approved development projects in `~/.local/state/appweval/targets.yaml` (mode `0600`, parent `0700`). See [setup and permissions](docs/target-policy.md#development-configuration-selection) and the [synthetic example](examples/targets.example.yaml). This private file is now required for supervised access, including existing projects. Adding a read-only target does not require a rebuild.

From a trusted build, check the link offline first. For approved online checks, use a private terminal and supply the expected non-secret account ID independently of the consumer YAML:

```bash
cli=.dart_tool/appweval
"$cli" operator check --config "$CONFIG"             # offline, no login
"$cli" login --project "$PROJECT_ID"
"$cli" doctor --config "$CONFIG" --authenticated --actor "$ACTOR"
"$cli" operator preflight --config "$CONFIG" --actor "$ACTOR"
"$cli" logout --project "$PROJECT_ID"
```

To avoid repeating the Console account ID, set `operatorActor: 'ACCOUNT_ID'` for the project in your private `targets.yaml`. Omit `--actor` during interactive preflight or authenticated doctor to choose reuse, a one-time replacement, or cancel. For an explicitly approved noninteractive read, use `--actor @saved`. The CLI still authenticates and the selected account must match. See [operator selection](docs/target-policy.md#operator-account-selection).

`doctor` stays offline unless you pass `--authenticated`. Use `--worktree` for a separate consumer checkout. `operator preflight` skips package discovery. It checks project identity and any database, table and function requirements in the [trusted target registry](docs/target-policy.md#development-configuration-selection). The consumer YAML selects a reviewed project; it cannot authorize one. Without resource requirements, preflight checks identity only. See [session scope and recovery](docs/fixtures.md#supervised-todo-operations).

### Verify rows from an existing fixture workflow

A consumer can emit a [fixture receipt](docs/fixtures.md#verify-a-consumer-fixture-receipt) instead of handing its seed or cleanup code an operator login. With `fixture-read` explicitly granted in the private policy, run these checks on either side of the consumer's cleanup:

```bash
appweval operator verify-fixture --config "$CONFIG" --actor "$ACTOR" --receipt run.json --expect present
# Run the consumer's separately authorized cleanup. Keep the original receipt.
appweval operator verify-fixture --config "$CONFIG" --actor "$ACTOR" --receipt run.json --expect absent
```

Both commands are read-only. Match `receiptSha256` across reports. The receipt selects no commands and grants no permissions.

### Existing supervised workflows

`operator schema-plan --config examples/rfg.yaml --source CHECKOUT` translates the pinned active RFG table catalog to a [CLI 28 proposal](docs/target-policy.md#structural-schema-planning). It is offline by default and cannot apply changes. A separate supervised `operator schema-apply --config examples/rfg.yaml --source CHECKOUT --actor ID --approve apply-schema` exists; it requires the isolated operator login and exact preflight, refuses a nonempty database, and stops unresolved without retry after any ambiguous mutation. **Do not rerun:** the dedicated RFG schema is complete and independently verified. See `PROGRESS.md` for the interrupted apply and approved continuation.

To check a [multi-file development base](docs/target-policy.md#development-configuration-selection) offline, run `.dart_tool/appweval fixture preflight --todo --appwrite-config appwrite/dev.config.json` from the worktree root. Supply an existing relative path. This validates the link and resource includes without logging in or switching the active project.

Optional: `bash test/appwrite_cli.sh` compiles the [offline fixture command harness](docs/fixtures.md#appwrite-cli-contract-offline) with Dart and exercises the installed npm Appwrite CLI 28.19.0 on Linux x64 with Node, Python 3.11+, OpenSSL and Bubblewrap. It also runs the compiled `appweval` operator against two HTTPS loopback peers. The test creates its certificate, trust store and login homes inside the disposable namespace. No real credentials, deployment or project are used. For a real, explicitly approved one-task cycle, see [Supervised Todo operations](docs/fixtures.md#supervised-todo-operations). This separate command requires a private Appwrite CLI login; ordinary `fixture` commands stay offline.

From this repository root, run `.dart_tool/appweval fixture preflight --todo --json` to compare `examples/task_board/appwrite.config.json` with the [built-in test allowlist](docs/target-policy.md#task-board-only). No root access, system configuration or login is needed. A match does not enable live writes. Without `--todo`, preflight stays blocked until both pilots have approved targets. Run `.dart_tool/appweval fixture plan` to preview the local fixture lifecycle or `.dart_tool/appweval fixture cycle --json` to run it once with a fresh synthetic fixture. See [fixture setup and recovery](docs/fixtures.md) for preparation, verification and scoped cleanup. These fixtures do not connect to a backend.

## Read-only monitoring snapshot

Use `appweval inspect --last --summary` or `appweval inspect --run ID --summary` with the same worktree, config and link used for the run. This local JSON view returns short hashes of project and worktree paths, run ID, outcome, check numbers and states, test counts, duration, runner type, first failed trace position when available, fixed diagnostic categories, single-digit expected/actual comparisons and sandbox cleanup. It preserves the original exit code. A blocked lookup has no run ID. Names, paths, command lines, raw assertions, labels, logs and screenshots are excluded.

This is the last saved state, not a heartbeat. `running` on a check means it started; an unfinished journal retains `interrupted` until finalized. During a check, the runner samples changes in test counts and bounded trace events once per second. For traced UI actions the summary reports the first failing action if available, otherwise the last recorded one, without input values or widget labels. Sandbox exit is not proof of backend cleanup. Use ordinary `inspect` privately for details. This option alone starts no server.

To follow a run locally, compile the current CLI to `.dart_tool/appweval` and use the reviewed appwlocal `appweval/monitor` branch (`85e494f` or compatible). Start the monitor before the tests, from the trusted toolkit checkout:

```bash
tools/monitor "$PWD" --config examples/task-board.yaml | \
  APPWLOCAL_MONITOR_WORKTREE="$PWD" APPWLOCAL_MONITOR_CONTEXT="$PWD/examples/task-board.monitor.json" \
  node .dart_tool/appwlocal-monitor/server.mjs --monitor 0
```

Open the printed loopback URL. In a second terminal run `tools/ci consumer "$PWD" --config examples/task-board.yaml`. For another project use its absolute worktree and the same `--config` and `--link` as its checks. The feed polls the latest saved journal every two seconds. It can miss intermediate states and short runs. The last eight observed runs are held in memory. Select a run to pin its summary, or choose **Follow latest**. The feed indicator measures recent snapshots, not test liveness. Ctrl+C stops the pipeline.

`APPWLOCAL_MONITOR_WORKTREE` opts into displaying the selected worktree locally. Set it to the same checkout as the feed. The monitor matches the canonical path hash before showing `~/…` (just the folder name outside home). Omit it if folder names are sensitive. The context file can also name the repository and the app folder relative to the worktree.

For meaningful labels, supply a trusted description file like [the Task board example](examples/task-board.monitor.json). Use only public text. Pin `configHash` to the SHA-256 of the reviewed config. Each label matches a suite, `mode` (default `tests`), optional `scenario` and exact `define` override. The feed sends an opaque selection digest, never those raw inputs. Review the labels when the config or test intent changes. Without a match, the dashboard shows generic test types. Descriptions explain the intended checks; they do not attest to the result. Use `testType` (`widget`, `unit`, `unit-contract`) and `backend` (`simulated`, `none`) for reviewed offline tests. Unknown backend coverage stays unspecified. Only a [paired offline journey](docs/tracing.md#paired-offline-trace) with matched execution, audit, worker attempt and verified output is identified as local end-to-end execution. This feed never claims live Appwrite verification.

### Follow checks on your phone

On the Linux desktop, use the reviewed appwlocal `appweval/monitor` checkout at `9aef49e` or compatible. Start the separate read-only monitor before the first evaluation:

```bash
APPWLOCAL_MONITOR_CONTEXT="$PWD/examples/task-board.monitor.json" \
  tools/monitor-tailnet "$PWD" --config examples/task-board.yaml
```

The launcher requests your desktop browser once after binding. Bookmark the printed `http://<Tailscale IPv4>:4174/` on the phone. Leave this terminal running for subsequent checks; Ctrl+C stops it. Ordinary `verify` never starts a listener. No separate password is required. Anyone allowed by your existing tailnet policy to reach this device on TCP 4174 can see the summaries and reviewed descriptions. The server matches the CLI address to `tailscale0`, omits the local worktree display path, and does not fall back to LAN or wildcard binding. Do not proxy or forward the monitor, or expose the function management dashboard. See [security policy](SECURITY.md).

### Retry or cancel one offline suite

Use the trusted appwlocal monitor checkout at `41f7c91` or compatible in `.dart_tool/appwlocal-monitor` and rebuild the toolkit CLI (`dart compile exe bin/appweval.dart -o .dart_tool/appweval`). Stop the read-only monitor first: both tailnet modes use port 4174. Verify the phone’s IPv4 in Tailscale before selecting it. From the trusted toolkit root:

```bash
read -rp 'Controller Tailscale IPv4: ' phone
APPWLOCAL_MONITOR_CONTEXT="$PWD/examples/task-board.monitor.json" \
APPWLOCAL_MONITOR_OPEN=1 node tools/controlled-monitor.mjs \
  "$phone" "$PWD" "$PWD/examples/task-board.yaml" board EXPECTED_RECEIPTS=2
```

This immediately runs the Task board widget suite with a deliberate mismatch (two receipts expected, one produced). Omit `EXPECTED_RECEIPTS=2` for the normal check. For another project, use its absolute worktree, absolute config (or `-` for the default), one suite and matching public context, or omit the context. For desktop-only testing use `127.0.0.1` instead of the phone address and open the printed loopback URL.

On the selected phone open the printed URL. Choose **Retry failed suite** after the sandbox exits, then **Cancel this run** while the retry runs. Confirm the final outcome and cleanup in recent runs. Acceptance alone does not prove cancellation. Only a failed test with confirmed sandbox exit is retryable, up to three retries per session. A changed plan blocks launch. Review and restart locally to change inputs or expectations. Other permitted viewers get summaries only.

Ctrl+C stops the session. The launcher prints the private `.dart_tool/control-*/audit.jsonl` path for attempt IDs, parent links, actions and outcomes. Keep this local. `node test/controlled_monitor.mjs` exercises the failure and cancellation path on loopback using the restored example.

## Local CI

Run `tools/ci` in a reviewed toolkit checkout for the required offline checks below, including source and compiled self-tests. It stops on failure and removes its temporary executables. It does not install hooks, push code or run the optional browser, appwlocal or Appwrite CLI probes.

Run consumer checks separately after restoring the toolkit and consumer dependencies:

```sh
tools/ci consumer "$PWD" --config examples/task-board.yaml
tools/ci consumer /absolute/path/to/project --suite client
```

This calls offline `verify` and preserves its JSON, evidence and exit status. Review `plan` first. Relative config paths are resolved from the toolkit root. Keep output private. A failing baseline is a failure, not an exemption.

For an optional local Git gate, call `tools/hooks/pre-commit` from your existing pre-commit hook in this **trusted toolkit checkout only**. It refuses unstaged tracked changes, then runs toolkit CI against the working tree, including untracked files. It is not a clean-room evaluation of the index. Do not enable it for untrusted branches or replace existing hooks. Test it without committing via `git -c core.hooksPath=tools/hooks hook run pre-commit`.

## Self-tests

```sh
dart analyze bin lib test
dart test/self_test.dart
env -u APPWEVAL_DART dart test/function_guard.dart  # standalone endpoint refusal
dart test/cancel_probe.dart
dart compile exe bin/appweval.dart -o .dart_tool/appweval
dart test/self_test.dart .dart_tool/appweval
dart test/execution.dart .dart_tool/appweval  # requires /usr/bin/bwrap
dart test/fixtures.dart .dart_tool/appweval   # disposable project links and fixture recovery
dart test/schema_apply.dart                  # fake reviewed-schema preflight/apply path
dart compile exe test/cancel_probe.dart -o .dart_tool/cancel
.dart_tool/cancel
```

Optional: `bash test/appwrite_cli.sh "$RFG_CHECKOUT"` also checks all 152 planned Databases requests with the installed CLI against an isolated loopback fake. Without the checkout argument it skips the full catalog test.

Tests use temporary worktrees, a synthetic SDK and loopback HTTP fakes. The cancellation probe stops its own sleep process. No live service, Flutter installation or credentials are required for self-tests.

See [progress](PROGRESS.md), [pilot runbooks](docs/pilot-runs.md), [pilot history](docs/pilots.md), [decisions](docs/decisions.md), [safety](SECURITY.md) and the [implementation checklist](IMPLEMENTATION_PLAN.md).
