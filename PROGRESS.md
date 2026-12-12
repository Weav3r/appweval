# appweval progress

## Phase 0: offline baseline verified, approval pending

- Initialized local Git on `main` with no remote. Preserved both original plan files. Added README, agent instructions, security policy and sensitive-file exclusions.
- Built a dependency-free Dart `doctor --json` prototype. It identifies the selected Git root and commit only. Non-offline profiles are blocked.
- Compared source and compiled execution in `docs/decisions.md`. Distribution is undecided.
- Recorded both pilot inventories, candidate commands, hazards, unknowns and proposed acceptance criteria in `docs/pilots.md`.
- Verified formatting, `dart analyze`, VM and compiled CLI self-tests on Linux x64 with Dart 3.10.8 and Git 2.56.0. Synthetic worktrees covered detached HEAD, symlink selection, inherited Git variables, a monitor hook, invalid Git metadata and offline refusal. Loopback fakes covered workspace selection and account success/denial. Both direct-child cancellation probes observed SIGTERM exit -15.

## Pilot status

School Report Git identity passed at `a06e0b1`, Phoenix at `350fe70`. On recheck, RFG Git identity passed on `feature/care-note-read-reuse` at `4fbe4d5`. Both FVM links resolve. Verified Flutter tags and Dart versions for School Report (3.41.0 / 3.11.0), RFG client (3.50.0 / 3.14.0) and RFG backend (3.24.3 / 3.5.3). The earlier access blockers cleared without repair. No consumer tests, migrations, fixture operations, live requests or deployments ran. Current product results are unknown.

## Next gate

Confirm the student ID policy and attendance confirmation journeys and whether to keep pinned Dart source for development, deferring binary distribution. Phase 1 still needs configuration, toolchain diagnosis and safety checks. Phase 2 execution and evidence are not implemented.
