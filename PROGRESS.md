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
- Live operations are denied unconditionally. The unchecked live target proof and Phoenix provisioning split must precede any live use. No live policy format, credential access or Phoenix migration was introduced.

## Next gate

Phase 2: build offline test planning, focused verification and private evidence. Start with a synthetic reproducible failure. Keep distribution and final journey acceptance open for explicit sign-off. Before running consumer code, verify the execution environment can isolate credentials and prevent unintended network access.
