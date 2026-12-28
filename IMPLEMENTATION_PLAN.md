# appweval implementation plan

Status: offline execution and evidence implemented. See PROGRESS.md for verification and limitations. Unchecked items and later interfaces describe future behaviour. This plan does not authorize provisioning, deployment or live mutations.

## Goal

Let an agent reproduce a bug, edit code, operate the running Flutter app, inspect the backend result, fix failures and repeat without requiring the developer to drive the UI. Give the developer a short report they can review from a phone showing what passed, what failed, what was never tested and whether cleanup succeeded.

The first end-to-end release must work in both School Report and RFG. A second agent should be able to repeat the same journey in another worktree without borrowing a developer login, guessing record IDs or touching production.

## Boundaries

| Owner | Responsibility |
| --- | --- |
| `~/Projects/appweval` | Independent CLI, versioned configuration, safety checks, execution, evidence, adapters, self-tests, docs and reusable agent skill. |
| Existing Appwrite CLI (`appwrite`) | Resource provisioning and deployment through existing operator workflows. Fixture creation, independent backend reads, verification and targeted cleanup through reviewed project commands. |
| `~/Projects/appwlocal` | Function lifecycle, runtime logs and execution archive. Later, a phone view of evaluation results. Integrate through its HTTP API. |
| Consumer repository | `.appweval/` configuration, scenario definitions, fixtures, assertions, UI selectors and package-specific tests. Tests remain usable without appweval. |
| Operator or CI administrator | Approved targets, provisioning, private credentials, devices, retention policy and trusted acceptance tests. A candidate branch cannot grant itself access. |

Do not build another function runner, schema migration engine, Flutter test framework or mandatory hosted service. Keep domain concepts such as orgs and assemblies in consumer adapters. Offline checks must not require Pi, a dashboard, Appwrite credentials or a specific Git layout.

### Appwrite CLI is the backend operations tool

Reuse the installed `appwrite` CLI and the projects’ existing scripts that invoke it. Do not build a parallel admin client, credential store, relay, host package or per-project daemon. `appweval` selects reviewed operations, checks the target and ownership, coordinates retries and records sanitized evidence. Flutter and function SDKs still perform normal application actions. A privileged CLI read cannot prove what a guest can see.

- **Configuration selection:** use [native multi-file development bases](docs/target-policy.md#development-configuration-selection) with shared resource definitions. Pin the explicitly selected base with `--config-file` for every project-scoped CLI operation. Never switch defaults or edit the original file.
- **Provisioning and deployment:** keep the existing Appwrite CLI workflow separate and explicitly approved. Never run `appwrite push`, create a project or key, reset data or change schema as a side effect of verification. Never use RFG’s prohibited configuration.
- **Fixtures:** use an isolated CLI context for the approved test endpoint and project. Never inherit a developer login, change their CLI defaults or discover configuration from the candidate checkout. Keep secrets out of arguments, reports and logs. Block live work if the approved authentication or target cannot be verified.
- **Verification and cleanup:** use version-checked CLI commands and structured output. Check exact tenant, actor, run and record ownership. Journal IDs, delete only confirmed fixture records in dependency order and independently verify absence. Reconcile uncertain results before retry. Do not replace missing CLI capabilities with a new service.

## Pilot baselines

### School Report

- Flutter: `~/Projects/simple_school_report`. Reuse `test/features/students/`, `test/features/org_settings/`, `integration_test/cts_readable_warnings_matrix_test.dart` and `docs/readable_class_summary_warnings_test_results.md`.
- Phoenix currently lives under `~/Projects/appw_functions/school_functions/phoenix` in the parent Git repository. Reuse `test/integration/`, `tool/it_prepare.dart` and the test contract. The integration harness can patch schema even without bootstrap schema sync. An empty project allowlist currently skips the project check. Both gateway and pipeline suites currently test org creation, not worker completion.
- Local Phoenix workspace: `~/Projects/oci_appwrite/local`. Recompute and PDF sources are under the Flutter checkout's `appwrite/school_functions/`. Both workspace configurations advertise overlapping functions. Resolve the real entrypoint, not just the function name. Keep the promotion worker dry-run only with processing disabled.
- Flutter function routing and direct Appwrite clients select targets separately. Localhost does not imply test data. Do not trust saved sessions or use the fixed-target CTS score writer for automatic setup.

### RFG

- Reference worktree: `~/Projects/rfg_app/.worktrees/care-note-read-reuse`, branch `feature/care-note-read-reuse`, inspected at `4fbe4d5`. Reconfirm the requested worktree at run time. The Riverpod 3 migration resolved the older checkout's `custom_lint` conflict.
- Respect the worktree's `AGENTS.md`, FVM pin and lockfiles. Backend packages have a separate verified Dart 3.5.3 SDK through Flutter 3.24.3. Do not upgrade packages, replace dependencies or switch SDKs to bypass a failed check.
- Never modify, import or deploy `api_config/appwrite.json`. Review `scripts/build_dev_apk.sh`, `.handoff/care-dev-sample-fixtures.md` and `api_config/dev_verification/`. Reuse the existing dev seeders and verification scripts after reviewing their target guards and side effects.
- `main` and `awr_func` are request handlers. `users_parity` handles events. Simulated events do not prove actual Appwrite delivery. Isolate notifications, emails, SMS and other external effects.

## Release sequence

| Milestone | Scope | Proof |
| --- | --- | --- |
| Offline preview | Phases 0–2 | Identify both worktrees, select tests, run offline and save reproducible results. |
| First end-to-end release | Phases 3–6 | One isolated UI-to-backend journey in each app, with a known failure, retry and verified teardown. |
| Agent debugging | Phases 7–8 | Interactive inspection, request correlation, worker outputs and event delivery. |
| Shared operation | Phases 9–10 | Phone review, CI, independent agent evaluation and third-project onboarding. |

Each phase ends in a runnable demonstration, tests, updated documentation and a list of remaining limitations. Do not block the pilots on a finished dashboard or full platform coverage.

## Phase 0. Repository and baseline

- [x] Initialize `~/Projects/appweval` as an independent Git repository if needed. Add `README.md`, `AGENTS.md`, sensitive-file ignore rules, a security policy and short decision records. No remote or publication without approval.
- [x] Prototype a standalone Dart CLI independent of consumer dependency graphs. Compare a compiled binary with a pinned runtime for installation, subprocess cancellation, structured output and portability. Record the decision before adding dependencies.
- [x] Inventory safe test commands, SDKs, package boundaries, generated files, fixture tools and existing failures for both consumers. Do not run an unrestricted backend test suite if it may start live integration tests.
- [x] Create a synthetic Git repository with two worktrees, fake Appwrite responses and a simulated appwlocal API for toolkit self-tests. Use no real credentials.
- [ ] Agree on the two pilot journeys and their independent acceptance criteria.

**Exit:** self-tests run offline after dependency restoration. Both pilots have a documented baseline and explicit unknowns.

### Parallel track: Phoenix migration

Treat the migration as a separate School Report change, not a prerequisite for appweval. Support both layouts until cutover.

- [ ] Identify authoritative refs, outstanding worktrees, uncommitted changes, historical paths and shared files. Back up refs and working changes separately. Audit historical files for secrets before import.
- [ ] Extract Phoenix history in a disposable clone and rewrite paths under `appwrite/school_functions/phoenix/`. Retain the commit map. Compare source trees, authorship, dates and representative histories. Review the merge on an isolated Flutter branch. Preserve the original repository.
- [ ] Validate builds, package vendor parity, integration tooling, appwlocal source resolution, docs and CI. Update configuration only through approved project workflows. Leave canonical schema docs and scripts with their existing owner unless separately approved.
- [ ] Document switching the authoritative workspace and rolling back to the old profile. Do not remove live resources or original history.

**Exit:** the selected profile resolves the intended Phoenix revision before and after migration with no silent fallback to the primary checkout.

## Phase 1. Discovery, configuration and safety

- [x] Implement `init --dry-run`, `doctor`, `--project`, `--worktree`, `--profile` and `--json`. Discover the Git root from the selected path, resolve symlinks and record linked repository revisions. Require a choice on ambiguity. Never choose a worktree by age or commit count.
- [x] Define versioned `.appweval/config.yaml` with package roots, toolchains, function entrypoints, capabilities, profiles and test mappings. Reject unsupported versions, unsafe paths and ambiguous targets. Do not overwrite existing files.
- [x] Compare the tracked Appwrite project link with the trusted toolkit's built-in test project and endpoint allowlist. Keep credentials separate. Default to offline mode. A repository can narrow permissions but cannot grant itself more. Never execute project hooks during discovery.
- [x] Check SDKs, lockfiles, generated sources, runner availability, ports, devices and fixture prerequisites. Distinguish optional capabilities from blockers. Never install dependencies, rewrite lockfiles, run code generation or switch branches during diagnosis.
- [x] Deny all live access and mutations in the offline preview, including repository-provided target aliases.
- [x] Implement and test the offline policy gate for an explicit trusted endpoint, dedicated project, database, tenant, actor, per-role runtime identities and permitted operations. Reject unknown, mixed, production or stale observations.
- [ ] Deferred until development, optional staging and production setups are defined. Revisit when direct production access is appropriate and how it should be authorized. Before enabling live access, obtain independent evidence from each real client, direct database connection, function and worker. Verify agreement through the policy gate before operations and recheck before mutation.
- [x] Keep project creation, API key creation, schema changes, deployments and full resets out of normal verification.
- [x] Split Phoenix provisioning from validation and require a nonempty project allowlist before using its harness (implemented on `appweval/phoenix-safety`, not yet merged).

**Tests:** detached HEAD, dirty tree, stale symlink, wrong SDK, absent allowlist, conflicting targets, untrusted hooks and production-linked dev alias. Assert zero mutation on refusal.

**Exit:** `doctor --json` describes the exact checkout and toolchains for each pilot, what can run safely and why any live step is blocked.

## Reference app before Phase 2

- [x] Build a small Flutter/Riverpod task board with a synthetic anonymous session, two in-memory tables, Dart task logic and a simulated completion worker.
- [x] Check both packages with `doctor`. Run the focused backend tests, widget journey and native Linux journey. Verify isolation, duplicate handling and scoped cleanup.
- [x] Demonstrate a deliberate receipt-count failure after cleanup and a passing retry.
- [x] Run the example through appweval's execution and evidence commands. Keep the School Report and RFG release gates unchanged.
- [x] Prepare the separate [Task board test project](examples/task_board/APPWRITE.md) in Test Org. Verify anonymous auth configuration, row security and schema metadata without touching the pilots.
- [x] Exercise the Task board TablesDB SDK contract with two synthetic guests, a second run, scoped cleanup and the Flutter widget. Use an offline transport; this is not live verification.
- [x] Verify the actual Dart function via appwlocal in Docker and check unauthenticated visibility on both dedicated Todo tables.
- [x] Add a standalone Todo policy preflight and check the image ID and loopback port of the running smoke container. Neither check authorizes live writes.
- [x] Confirm the real Todo project and Test Org using the operator-authorized Appwrite CLI, pull settings into `examples/task_board/appwrite.config.json` and verify both tables’ metadata without reading rows or deploying.
- [x] Run one explicitly authorized, operator-scoped Appwrite CLI fixture cycle on the real Todo project. Create one incomplete task, verify ownership and persistence, delete only that row and check both tables for residue.
- [x] Automate `fixture cycle` under one run lock, with separate verification and cleanup results. Test twice using the installed Appwrite CLI against the isolated fake, including verification failure and late residue.
- [x] Verify direct owner CRUD and cross-guest denial for two real anonymous sessions on Todo in one operator-approved run. Remove the rows and accounts and verify both sessions are invalid.
- [x] Connect an opt-in Linux Flutter journey to anonymous Todo sessions, verify persistent task reads, repeated completion, owner receipt visibility, duplicate rejection and scoped operator teardown across runs.
- [x] Verify automatic trusted completion delivery and receipt authorization without an operator creating the receipt. Two native Flutter runs, four successful worker executions, separate guest visibility and scoped cleanup.
- [x] Add a separate operator-only Todo CLI path for private login, authenticated preflight, approved one-task cycles, pending inventory and scoped recovery. Verify unauthenticated refusal and the isolated fake lifecycle.
- [x] Run the supervised command against Todo twice with an approved operator and independently confirm live cleanup after each cycle.
- [x] Confirm isolated Todo logout and refusal of subsequent authenticated preflight.
- [x] Replace the project-specific login with one isolated CLI session, explicit YAML development links, authenticated discovery and supervised operator commands. Test two projects in different organizations with one disposable login and refusal after logout.
- [x] Verify the shared session against Task board and the dedicated RFG project with the operator, without changing data.
- [ ] Integrate approved Todo fixture setup, independent assertions and cleanup into the automated Appwrite CLI runner. Verify the CLI identity, least privilege, scoped access and teardown independently of guest sessions.
- [ ] After approval and isolation checks, verify real Appwrite authentication, persistence and event delivery.

## Phase 2. Offline execution and evidence

- [x] Implement `plan`, `verify --changed`, explicit suites, `inspect --last` and `rerun --failed`. Show the planned checks, owning directories, capabilities and side effects before execution.
- [x] Select checks using declared path mappings, merge-base, staged, unstaged and relevant untracked changes. Include shared-package consumers and endpoint contracts. Fall back to broader safe coverage for unknown changes. Never pass an empty plan.
- [x] Run Flutter with project FVM, Dart from the function package with its declared SDK and Go through an explicit adapter. Do not expose operator secrets to candidate code. Run untrusted submissions in isolated environments.
- [x] Stream progress, capture test counts, timings, exit codes, failure excerpts and revision fingerprints. Produce versioned JSON and a short Markdown report. Preserve the original failure when retrying.
- [x] Implement timeouts, cancellation, process-tree cleanup and an interruption journal. Keep evidence private and outside consumer Git trees. Redact credentials and personal data before writing. Configure expiry and size budgets.

**Tests:** analyzer failure, skipped suite, noisy successful command, zero tests, hang, cancellation, redaction canaries and interrupted report writes.

**Exit:** run School Report student policy tests and RFG attendance tests from the selected worktrees. Demonstrate a synthetic failure with a reproducible command. No dashboard or backend required.

## Phase 3. Function orchestration through appwlocal

- [x] Locate Appwrite manifests with Git and [list declared functions offline](README.md#discover-appwrite-functions) without starting appwlocal or inspecting credentials.
- [x] [Select required functions by ID](README.md#select-functions-by-id) from the chosen manifest without copying runtime definitions into evaluation configuration. Planning never authorizes execution.
- [x] Match selected functions to a dedicated appwlocal workspace using read-only state. No execution authority is implied.
- [x] Extend the existing lifecycle to [reviewed credential-free exports](docs/appwlocal.md#approved-local-consumer-functions) with explicit source approval, standard starts and archive-backed ownership checks. Exercise the dashboard with a simulated CLI.
- [ ] Verify a separately approved consumer start with the actual CLI and isolated runtime. Confirm the running build matches the approved revision independently of local source hashes.

- [x] Implement an HTTP adapter using `~/Projects/appwlocal/API.md`. Discover workspaces via `/api/state`. Match canonical paths and entrypoints. Track owned versus borrowed runtimes.
- [x] Implement `up`, `status`, `invoke` and `down`. Use the configured exact Origin for JSON POSTs. Poll accepted actions to readiness and probe a safe application endpoint. Check transport status, inner function status and application response separately. Treat truncated evidence as incomplete.
- [ ] Fingerprint sources, vendored dependencies, runtime versions and relevant non-secret configuration. Detect stale prebuilt bundles. Rebuild only owned runtimes when authorized. Never restart another developer's process to resolve a conflict.
- [x] Lease function IDs, source directories, ports and devices. The existing runner prevents simultaneous use of the same function ID or source. Serialize conflicts or report `blocked`; separate ports alone are insufficient.
- [x] Record stable dashboard execution IDs for dashboard invocations. Direct Flutter requests need separate tracing. Keep the management API on trusted interfaces. Origin checks are not authentication.

**Tests:** accepted but failed startup, stale bundle, wrong path, busy runtime, timeout, nested HTTP 500, truncation and lost runner. Then use the bundled appwlocal smoke example without consumer credentials.

**Exit:** smoke success and deliberate function failure are classified correctly. Shutdown leaves borrowed services untouched.

**Exit verified:** [Dashboard checks](docs/appwlocal.md) passed against the real Go Docker function and both fixture flows. Direct Flutter tracing remains separate. The source pins cover only the two examples; prebuilt bundles are refused, not rebuilt. General bundle freshness and rebuild support remain open.

## Phase 4. Fixtures and scoped cleanup

- [x] Exercise the installed Appwrite CLI against a disposable loopback fake with a fresh home: two create/read/list/delete cycles, a failed delete acknowledgement and an untouched foreign run. Check deployment help only.
- [x] Connect the shared `fixture` and `cleanup` command handler to the installed CLI in a sandbox-only test harness. Verify journal recovery, dry-run, scoped reads, explicit retry, changed ownership, overlapping runs and quarantine after an uncertain create.
- [x] Interrupt offline CLI cycles after confirmed allocation, remote deletion and the first absence checkpoint. Recover from pending handles without duplicate deletion and preserve a concurrent fixture.
- [x] Run two multi-resource cycles through the installed CLI against a loopback fake. Preserve a borrowed team and another run, resume a confirmed prefix, quarantine ambiguous creation and reconcile interrupted deletion in reverse dependency order.
- [x] Exercise cursor scans across dependent rows and worker executions on the isolated CLI peer. Refuse inconsistent pages and active work, including work appearing after the final delete. Live worker fencing remains unverified.
- [x] Fence per-run worker commits on the loopback peer. Verify read-only previews, late delivery denial, interruption recovery and isolation from another active run. This is not a live Appwrite fence.
- [x] Test fresh interactive CLI login, explicit project selection, actor and organization checks, rejection of conflicting targets and logout against a disposable fake. Do not infer live privileges from this test.
- [x] Check the real Todo CLI query shapes with fresh random IDs, read-only. Exercise table policy drift and unexpected receipts before and after deletion against the isolated fake.
- [x] Validate an explicitly selected development base and Appwrite resource includes offline. Reject mismatches, unsafe paths and ambiguous resource definitions.
- [x] Verify read-only CLI identity checks with two bases, shared includes, conflicting selectors, expired login and production refusal in the isolated CLI harness before enabling writes.
- [ ] Integrate the [Appwrite CLI workflow](#appwrite-cli-is-the-backend-operations-tool) with `fixture` and `cleanup` for approved live profiles. Verify exact version, isolated authentication, effective target and permissions before using reviewed commands. Keep offline checks independent of the CLI installation.

- [x] Define an adapter lifecycle: plan, prepare, verify prerequisites, describe, cleanup and verify cleanup. Return opaque handles, not credentials. Give each run a unique namespace. Journal resources as they are allocated.
- [ ] Distinguish borrowed read-only fixtures from disposable owned fixtures. Never clean up borrowed data. Validate roles, memberships, policy and derived state before driving the UI. Invalid prerequisites are blocked checks, not product failures.
- [x] [Review pilot fixture workflows](docs/pilots.md#phase-4-fixture-review) and check token output and exact-session retirement against the isolated CLI peer. Neither pilot workflow is approved for automated mutation.
- [x] Separate reviewed target records from operator dispatch and share read-only function, database and table checks. Test an unrelated synthetic contract without authorizing it as a live project.
- [x] Load supervised targets, exact endpoints, operation permissions and optional resource checks from private runtime YAML. Verify enrollment and removal with the same binary and keep write adapters pinned.
- [x] Allow per-project operator ID reuse on supervised reads with explicit selection, cancellation and a one-run override. Preserve independent account checks and explicit write approvals.
- [ ] TODO (deferred): when private directory access is available, save the supplied Console ID as `operatorActor` under `appweval-rfg` in `~/.local/state/appweval/targets.yaml`. Preserve mode 0600 and the existing grants. Verify reuse with an approved read-only preflight. Never commit the ID.
- [x] Exercise the compiled supervised CLI against three runtime-selected projects on two isolated HTTPS endpoints, including policy reload, permission drift and independent logout.
- [x] Add a project-independent supervised receipt verifier for existing consumer workflows. Reconcile scoped run and row ID inventories before and after consumer cleanup without executing consumer code or granting write access.
- [ ] Validate the generic handoff with independently approved consumer workflows. Keep seeding, cleanup and business rules in the consumers; do not add project-specific toolkit commands or adapters. Require verified targets and ownership before writes.
- [x] Rehearse registration, login, deadline enforcement and scoped retirement with an in-memory synthetic client. Verified independent CLI inventory and retirement against the simulated client inside Bubblewrap.
- [x] Simulate interruption before and after both actor retirement deletes. Verify exactly one CLI deletion per owned resource and read-only replay of clean state.
- [x] Kill and restart the offline retirement worker at three checkpoint boundaries and after each CLI delete. Verify recovery from the private checkpoint and fresh inventories.
- [x] Exercise interrupted session handoff in the sandbox multi-resource adapter, including missing or conflicting receipts, denied revocation, late sessions and account-last teardown.
- [x] Verify that two active sandbox runs reject exchanged or mixed session receipts and retire independently across interruption. Both use the same borrowed team.
- [x] Test both directions of cross-team read denial, positive controls and independent session revocation on the loopback peer without CLI credentials.
- [ ] Use least-privilege synthetic actors with short-lived sessions. Keep privileged assertions separate from the application actor. Include a second org or assembly for negative authorization tests.
- [ ] Implement dry-run cleanup, idempotent targeted deletion of owned test records and crash recovery. Drain or fence jobs first. Clean derived data, dependents, core records and operational markers in order. Use cursor pagination. Never delete schema resources. Quarantine uncertain ownership rather than guessing.

**Tests:** interrupted seeding, duplicate invocation, concurrent runs, foreign tenant, outstanding job, failed cleanup and a second cleanup attempt. Verify another run's resources remain intact.

**Exit:** both pilots can establish, verify and retire a minimal fixture twice without manual ID lookup. Report unresolved residue as a required failure.

- [x] Journal offline Todo allocation intents and confirmed sequences before teardown. Test lost task and receipt responses, quarantine, recovery before close and refusal of concurrent recovery.
- [x] Verify the [offline Todo SDK cleanup](examples/task_board/APPWRITE.md#offline-sdk-cleanup-and-recovery): synthetic guest expiry, cursor pagination, dry-run, ordered deletion, recovery after lost delete acknowledgements and protection of other runs.

**Checkpoint:** [Local synthetic fixtures](docs/fixtures.md) cover the lifecycle, read-only policy, prerequisite failures, concurrent namespaces, dry-run and repeated cleanup after interruption. Neither the bounded fixture store nor the simulated SDK proves pilot ownership, real guest expiry, worker fencing or live cursor behavior. [Pilot preflight](docs/target-policy.md#pilot-fixture-preflight) checks configuration only. Only Task board has an approved fixture mutation adapter. RFG preflight permits project identity reads; the supervised schema apply is complete and independently verified. Both pilots still need fixture approval; no machine policy installation is required.

## Phase 5. Flutter UI and scenario execution

- [x] Coordinate offline `run NAME` with package preflight, ordered readiness suites, a native Linux journey, consumer stage evidence and one inspectable cleanup report. Confirm that a failed suite prevents UI execution.

- [x] Discover existing Flutter `integration_test` scenarios and run one on a private headless Linux desktop with the pinned SDK, bounded execution and sanitized evidence. Block unsupported builds instead of substituting widget tests.
- [x] Demonstrate a controlled missing-widget failure, correct the expectation and rerun successfully without a developer session.
- [x] Provide a consumer-side target check and test it with synthetic Linux observations. Refuse mismatched Appwrite client bindings before session reads and recheck before the UI action. Do not treat these comparisons as live proof.
- [x] Provide a Linux debug-only synthetic function override in the journey namespace. Verify a UI invocation, reject management routes and prevent redirect or retry. No live function or dashboard forwarding.
- [ ] Launch with isolated application storage, identity and test configuration. Verify actor, tenant and backend before action. Provide debug-only function URL configuration for each platform. Keep runner management ports inaccessible to test devices.
- [x] Add optional consumer-side Flutter actions for finder-based navigation, semantic taps, bounded waits, text input and scrolling. Restrict runner hints to fixed categories associated with the first failed test.
- [x] Verify the revised text-entry confirmation on repeated Linux runs, including a rejected edit. Keep sign-in flows and business assertions in the consumer.
- [x] Support scenario manifests for existing tests with deadlines, ordered prerequisites and consumer-reported teardown. Check failure, timeout and missing reports on native Linux.
- [x] Describe actor roles, allowed operations and expected assertions without treating consumer declarations as authorization. Keep business logic in tested code.
- [x] Demonstrate local persistence by reading from a fresh Dart process. Verify a missing write fails even when the UI assertion passes. Record sanitized results and teardown.
- [x] Allow explicit, per-run capture of one reviewed synthetic Flutter widget. Save a bounded private PNG only on success, with normal evidence expiry. Screenshots do not count as backend verification.

- [x] Demonstrate a `RenderFlex` overflow and corrected layout. Exercise real loopback connection refusal, explicit retry, duplicate tap suppression and teardown after a failed retry on native Linux.

- [x] Exercise expired session, wrong actor and denied action against a synthetic loopback peer on Linux. Confirm no unintended changes and exactly one allowed write.

**Tests:** expired session, wrong actor, missing widget, infinite spinner, layout overflow, denied action, network outage and retry. Verify failed assertions still trigger cleanup.

**Exit:** an agent can start without a developer session, reach a verified screen, demonstrate a controlled failure and rerun after a change.

## Phase 6. Prove both pilot journeys

- [x] Create dedicated project `appweval-rfg` under Test Org and its enabled, empty legacy Databases resource `6468a7756a8261eb8f57` using Appwrite CLI 28.19.0. Independently verify project organization, database ID and empty collections. No other resources changed.
- [x] Adapt the 20 active tables to a CLI 28.19.0 workflow with shared operator identity checks, without using the CLI 12 migration helper. `schema-plan` remains offline/read-only.
- [x] Implement a separate `operator schema-apply --config examples/rfg.yaml --source CHECKOUT --actor ID --approve apply-schema` adapter with empty-database preflight, strict phase order, readiness/readback, private no-retry journaling and fake CLI coverage. The first approved run stopped at operation 83.
- [x] Independently inventory the interrupted apply: 20 private collections, 63 available scalar attributes, no relationships or indexes.
- [x] Complete the approved 69-operation continuation and independently verify all 20 private collections, 90 scalars, 13 parent and four generated child relationships, and 29 indexes.
- [x] Check the pinned 20-table plan offline against CLI 28.19.0 loopback requests, including reciprocal inverse definitions, indexes, defaults and private collection settings.
- [x] Add and test a dedicated Flutter target in the isolated RFG worktree (`7dfb55f`, `RFG_APPWEVAL=true`).
- [x] Build the isolated RFG Linux debug app and confirm its window opens offline.
- [x] Verify offline Linux navigation from phone to email sign-in with evaluator-only fallback fonts.
- [x] Upload the full RFG `awr_func` and independently verify the initially inactive Dart 3.5 build with no execution grants or service scopes.
- [x] Verify the deployed caller mapping before the approved Linux journey. Retire run-owned fixtures and credentials after testing. See `PROGRESS.md` for the activation history.
- [ ] Review full-router logging and permissions, configure synthetic caller mapping and verify controlled activation.
- [ ] Verify the authenticated Linux journey and both runtime targets. Android is not a prerequisite for Linux testing.
- [ ] Verify the existing swipe-based present/absent vote flow. Do not assume an open-window rule. Test vote persistence, duplicate submissions, self-vote and assembly eligibility, five-vote UTC daily cap, and independent storage assertions.
### School Report: student ID policy

- [ ] Create a school, teacher, class and second unrelated organization. Enable automatic IDs in the approved test environment.
- [ ] Enroll through Flutter without entering an ID. Verify the backend assigned one and the reopened form shows it read-only.
- [ ] Exercise manual policy, optional input and blank-edit preservation. Verify persisted values and deny access from the unrelated org.
- [ ] Demonstrate that a deliberately wrong expectation fails at the intended step in a disposable test. Restore it and repeat.

### RFG: crowdsourced attendance vote

- [x] Use synthetic same-assembly members and candidate data; inspect the real `POST /votes` implementation and test the swipe-right present and swipe-left absent paths. Both required a disposable controller fix (see `PROGRESS.md`).
- [ ] Repeat the Linux journey without a disposable patch once RFG resolves the [SDK parsing issue](docs/pilots.md#deferred-rfg-issue-attendance-suggestions-after-the-flutter-sdk-upgrade). Controller changes are outside appweval scope.
- [ ] Submit through Flutter, independently verify the deterministic persisted vote, retry and confirm exactly one vote. Test self-vote, cross-assembly and weighted eligibility refusals, duplicate behavior and the five-vote UTC-day cap.
- [ ] Check UTC date filtering and visible errors for refused votes. Do not send real notifications.

- [x] Write [local pilot runbooks](docs/pilot-runs.md) and verify the focused offline commands against both selected checkouts.

**Release gate:** run each journey twice from clean fixture state and once in another worktree. Require correct negative results, verified teardown, no cross-run contamination and no manual intervention after provisioning. Publish the runbooks after review. Do not claim end-to-end coverage until the gate passes.

## Phase 7. Interactive debugging and tracing

- [x] Evaluate the existing Linux integration binding for one-shot traces and discover the installed Dart MCP tool surface in isolation. Record [driver limits](docs/tracing.md#driver-review-and-remaining-limits).
- [x] Validate Linux modal route state, semantics categories, preset synthetic edits and pixel-free screenshot preflight. Keep image saving in successful one-shot journeys.
- [x] Evaluate remaining [driver gaps](docs/tracing.md#driver-review-and-remaining-limits): observe root-isolate errors, refuse unowned attach, document child-isolate limitations and defer unsupported platform execution to Phase 8.
- [x] Implement a [runner-owned Linux session](docs/tracing.md#interactive-linux-session): launch, inspect named widgets, tap, observe framework errors, reload, retry and detach. Keep controls in a debug-only companion. Confirm hot-reload fixes with a clean launch.
- [x] Bind a dispatched Flutter tap to one request, validate execution, enqueue and worker receipts, and reproduce a failed then corrected [offline queue journey](docs/tracing.md#follow-a-queued-request). Distinguish consumer claims from independent evidence.
- [x] Propagate a generated request ID on a separate owned synthetic `invoke --trace` and check the exact execution against the appwlocal archive. Never attribute whole-run logs to one request.
- [x] Verify opt-in Phoenix request echoes and append-only request-to-job audit metadata with fake tables, including coalesced and requeued jobs. Isolated `appweval/phoenix-safety` commit `f5ae906`, not merged or deployed.
- [x] Verify worker attempt ownership, summary readback and persisted queue state in isolated School Report `6a60c39`. Exercise a synthetic Phoenix-to-worker handoff with a failed final write and a clean run.
- [x] Join a single Flutter request through Phoenix, a dashboard execution, queue ID and worker output on a [paired offline path](docs/tracing.md#paired-offline-trace). Match the observed claim to the exact attempt.
- [x] Show a bounded timeline identifying the last successful step and first reported failure. Link synthetic request/response pairs by echoed ID, distinguish them from nearby UI events, and inspect earlier runs by ID.
- [x] Validate offline attribution independently of Flutter markers using the dashboard archive, enqueue audit and worker snapshot. No traffic capture or proxy required. Live validation remains a separate gate.

**Exit:** follow a failed UI request to its backend cause, fix it and preserve sanitized before-and-after results.

## Phase 8. Async pipelines and platform coverage

- [x] School Report [offline coverage](docs/pilot-runs.md#phase-8-offline-checks): reuse healthy and missing-gradebook fixtures. Verify warning text, stale evidence, outage and retry in Flutter tests. Enqueue recompute, poll for a current derived summary, request a PDF and verify its tenant and expected synthetic content in the isolated worker pipeline.
- [ ] RFG: `users_parity` simulation exercised duplicate repair and unauthorized input. Real Appwrite delivery deferred by the user. Never report a simulated event as real delivery.
- [x] Add [bounded polling](docs/tracing.md#poll-one-job), terminal failure detection, retry diagnostics and stale-output checks. Test cancellation with outstanding jobs. Do not drain unrelated queues.
- [ ] Expand to Android emulator and web where supported. [Flutter web smoke](docs/tracing.md#offline-flutter-web-smoke) verified two screen sizes and network retry. Android image installation, emulator networking and native plugin checks are deferred by the user. Add physical devices and iOS only with appropriate hosts and operator approval.

**Exit:** a stalled worker, stale output or missing event cannot yield a passing pipeline. Reports identify platform and event origin.

## Phase 9. Phone monitoring and CI

- [x] Expose sanitized summaries through opt-in [read-only local appwlocal monitoring](README.md#read-only-monitoring-snapshot): reviewed project and suite descriptions, worktree tags, sampled counts and traced actions, bounded assertion diagnostics, links to recent snapshots and sandbox cleanup. Remote monitoring is opt-in; actual phone access remains unverified.
- [x] Implement opt-in retry and cancellation for one approved offline suite with session ownership, plan checks, a selected controller and local audit. Verify on loopback.
- [x] Verify retry and cancellation from the selected phone over Tailscale, including audit history and sandbox exit.
- [ ] Verify read-only access from a second tailnet peer and review tailnet restrictions. No arbitrary shell execution, raw archives or filesystem browsing.
- [x] Add [local toolkit CI](README.md#local-ci) for unit tests, fake API contracts, redaction, schema compatibility and cancellation. Run consumer checks separately, starting with offline Flutter and function tests. Record baseline failures explicitly. Remote CI remains deferred.
- [ ] Use protected runners for live tests, least-privilege credentials, concurrency limits and expiring evidence. Never expose test credentials to untrusted pull-request code.

**Exit:** a phone user can distinguish a product failure from a blocked environment and see cleanup state. CI reproduces the local offline check.

## Phase 10. Independent agent evaluation and onboarding

- [x] Ship a [reusable agent skill](.agents/skills/appweval/SKILL.md) and [short consumer instructions](docs/onboarding.md): identify risk, reproduce, implement, run focused checks, exercise the affected boundary, inspect failures, retry and report evidence. Document permission boundaries.
- [x] Separate exploratory checks from scored evaluation for reviewed offline Dart and Flutter submissions. Pin evaluator, acceptance suite, fixture, toolchain and baseline revisions outside candidate control. Isolate candidate code, credentials, device sessions and data namespaces. Worktrees alone are not security boundaries.
- [x] Compare two synthetic branches against identical criteria. Record behavioural outcomes, regressions, retries, duration, blockers and cleanup. Never average away a mandatory failure. Retain first failures and identify flaky retries.
- [x] Apply the comparison to two independently authored agent submissions.
- [x] Onboard a third Flutter + Appwrite Function project with `init --dry-run` (Split Tab, offline handler). No pilot-specific toolkit changes were needed. Include [adapter documentation and the configuration upgrade policy](docs/onboarding.md#adapt-a-flutter-client-and-a-function) in the repository.

**Exit:** two branches can be compared under the same trusted criteria without sharing accounts, runtime state or fixtures.

## Proposed layout and command contract

```text
appweval/
  bin/                    CLI entrypoint
  lib/src/                policy, configuration, execution, evidence, adapters
  test/                   unit, contract and synthetic worktree tests
  examples/               sanitized manifests and sample projects
  docs/                   decisions, operator runbooks and adapter guide
  skills/                 reusable agent instructions

<consumer>/.appweval/
  config.yaml             versioned project and package map
  scenarios/              named journeys and required checks
  fixtures/               reviewed setup and cleanup adapters
  assertions/             domain verification code
  profiles/               non-secret capabilities and target aliases
```

```sh
appweval init --dry-run
appweval doctor --worktree <path> --profile offline --json
appweval plan --changed
appweval verify --changed
appweval scenarios
appweval run student-id-policy --profile isolated-dev --device linux
appweval run attendance-confirmation --profile isolated-dev --device <emulator>
appweval inspect --last
appweval rerun --failed
appweval cleanup --run <id> --dry-run
```

### Run and evidence contract

- Resolve source, check permissions, acquire leases, prepare fixtures, execute, assert, collect evidence, clean up, release leases and finalize. Journal transitions for recovery after interruption.
- Record schema version, run ID, parent run, source revisions, dirty fingerprints, evaluator version, profile alias, platform, SDKs, outcomes, timings, evidence references, cleanup and unresolved risks. Do not copy raw source diffs or secrets.
- Outcomes: `passed`, `failed`, `blocked`, `skipped`, `cancelled`, `error`. A required check that did not run cannot pass. Explain optional skips. Record cleanup independently. Proposed exit codes: 0 pass, 1 assertion failure, 2 blocked or invalid configuration, 3 infrastructure or cleanup error, 130 interrupted.
- Machine output: stable JSON on stdout, progress on stderr, optional JSONL events. Human output: short summary, first failure, reproduction command, evidence path and outstanding cleanup.
- Store run files under a private OS state directory outside consumer repositories. Use restrictive permissions, safe filenames, allowlisted metadata and expiry. Treat screenshots, logs, URLs and API responses as sensitive. Store credentials separately and only as long as needed.

## Open decisions and first milestone

Confirm the CLI distribution model, dedicated targets for both pilots, approved provisioning process, isolated devices, trusted toolkit distribution and evidence retention. Resolve each before enabling the corresponding capability. Keep live and remote actions disabled by default.

Start with `doctor --json` and offline `verify` in a synthetic worktree. Then run both against the actual pilot checkouts. Demonstrate rejection of an unapproved target and correct selection of RFG's distinct client and backend SDKs. Produce one reproducible failure report before building live mutation, dashboard or scoring features.
