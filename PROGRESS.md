# appweval progress

## Phase 0: offline baseline verified, approval pending

- Initialized local Git on `main` with no remote. Preserved both original plan files. Added README, agent instructions, security policy and sensitive-file exclusions.
- Built a dependency-free Dart `doctor --json` prototype. It identifies the selected Git root and commit only. Non-offline profiles are blocked.
- Compared source and compiled execution in `docs/decisions.md`. Distribution is undecided.
- Recorded both pilot inventories, candidate commands, hazards, unknowns and proposed acceptance criteria in `docs/pilots.md`.
- Verified formatting, `dart analyze`, VM and compiled CLI self-tests on Linux x64 with Dart 3.10.8 and Git 2.56.0. Synthetic worktrees covered detached HEAD, symlink selection, inherited Git variables, a monitor hook, invalid Git metadata and offline refusal. Loopback fakes covered workspace selection and account success/denial. Both direct-child cancellation probes observed SIGTERM exit -15.

## Pilot status

School Report Git identity passed at `a06e0b1`, Phoenix at `350fe70`. On recheck, RFG Git identity passed on `feature/care-note-read-reuse` at `4fbe4d5`. Both FVM links resolve. Verified Flutter tags and Dart versions for School Report (3.41.0 / 3.11.0), RFG client (3.50.0 / 3.14.0) and RFG backend (3.24.3 / 3.5.3). The earlier access blockers cleared without repair. No consumer tests, migrations, fixture operations, live requests or deployments ran. Current product results are unknown.

## Phase 1: offline discovery exit verified

- Added `init --dry-run`, versioned YAML, explicit project/worktree selection, linked Git identity, per-package checks and optional environment hints. `examples/` supplies both pilot configurations without writing consumer files. See `docs/discovery.md`.
- Ran the README commands with Dart 3.10.8: offline locked restore, formatting, analysis, source and compiled self-tests and cancellation probes passed. Synthetic tests compared fixture contents across discovery and refusals, including a dirty detached worktree, wrong SDK, stale links, invalid paths, conflicting targets, production aliases and missing authorization.
- School Report `doctor` passed required client prerequisites. Linked Phoenix resolved to `350fe70` but remains optional and blocked: restored metadata says Dart 3.11.1 / Flutter 3.41.4, not an approved pin.
- RFG `doctor` passed client and `awr_func` prerequisites using separate toolchains. Optional `main` lacks a lockfile and restored package metadata. No consumer tests ran. No consumer files, schemas, devices or services were changed.
- Live operations remain denied unconditionally. No credentials, live services or Phoenix migration were used.

## Phase 1 follow-up: synthetic target safeguards

- Preserved School Functions work on `tmp/appweval-pre-safety`: `2d70dc4` captures the staged index, `2c876fb` adds tracked working changes and the new handler and test. The original `main` checkout and index remain in place. Private files, backups and an unreviewed local script were left untracked.
- Phoenix `appweval/phoenix-safety` at `5c19462` is based on clean `350fe70`, not the WIP snapshot. The isolated worktree is `.dart_tool/phoenix-safety`. Provisioning now requires explicit opt-in. Suite setup checks existing schema, user and allowance rather than creating them. Exact project allowlisting is mandatory. Focused analysis, both shell syntax checks and three offline tests passed using the existing lock and Dart 3.11.1. No integration suite ran. Review and merge separately before relying on these guards in the primary checkout.
- Added the machine policy parser, optional `doctor --check-policy NAME` and synthetic comparison of four independent identities. Analysis and source/compiled CLI self-tests passed. Missing machine policy correctly blocked the requested check (exit 2). No machine policy was installed.
- Open: independently attest actual isolated targets and runtimes before connecting a live adapter. A passing synthetic comparison is not proof of a live target. No production changes.

## Reference app: offline journey verified

- Built `examples/task_board` with Flutter 3.41.0 / Dart 3.11.0. The client and backend have separate locked packages. Both passed `doctor` with `examples/task-board.yaml`.
- Analysis, five Dart tests, one widget journey, one native Linux journey and the Linux debug build passed. Commands ran in a separate network namespace. Masking all of `/tmp` prevented one native launch from connecting to the display. Retrying with the host display sockets available and network isolation retained passed.
- `EXPECTED_RECEIPTS=2` failed as intended after cleanup (expected two, observed one, exit 1). The normal retry passed. See `examples/task_board/README.md` for commands.
- Flutter and Dart ran the tests directly. The SDK transport, tables and worker delivery are simulated. The function entrypoint was tested with a fake context. No console project, provisioning, deployment, live authentication, actual event delivery or changes to either pilot.

## Next gate

Phase 2: build offline test planning, focused verification and private evidence. Use Task board's receipt failure to check first-failure preservation and retry. Keep distribution and final journey acceptance open for explicit sign-off. Before running consumer code, verify the execution environment can isolate credentials and prevent unintended network access.
