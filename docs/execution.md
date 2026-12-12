# Offline execution

Use the standalone Dart SDK from the README. After compiling `bin/appweval.dart`, run from the appweval checkout:

```sh
cli=.dart_tool/appweval
$cli plan --changed --base HEAD --config examples/task-board.yaml
$cli verify --changed --config examples/task-board.yaml
$cli verify --analyze --config examples/task-board.yaml
$cli verify --worktree ../simple_school_report --config examples/school-report.yaml --suite client
$cli verify --worktree ../rfg_app/.worktrees/care-note-read-reuse --config examples/rfg.yaml --suite client,attendance
```

`plan` does not execute tests or write evidence. Review each package root, command and blockers. Test commands shown in the plan are for the sandbox, not host shell commands. `verify` streams progress on stderr and emits one JSON result on stdout. No selector means all declared suites. `--suite` takes comma-separated package names. Packages without tests are diagnostic only. Selected suites are required even if the package is optional for discovery. Test and analysis runs are separate.

`--changed` considers committed changes since the merge-base with `--base` (default `HEAD`), staged, unstaged and non-ignored untracked paths. `changes` prefixes match a file or directory boundary. Declare shared dependencies and API contract paths in all affected packages. Missing mappings, unknown files, linked suites or an empty diff select all focused suites. No runnable suites is a blocker. Git repositories with custom filters are refused for change detection.

## Reproduce a failure

```sh
$cli verify --config examples/task-board.yaml --suite board --dart-define EXPECTED_RECEIPTS=2
# Expected exit 1. The synthetic worker creates one receipt.
$cli inspect --last --config examples/task-board.yaml
$cli rerun --failed --config examples/task-board.yaml --dart-define EXPECTED_RECEIPTS=1
$cli inspect --last --config examples/task-board.yaml
```

The optional Flutter override accepts one `EXPECTED_` name with uppercase letters or underscores and a single digit. Do not pass secrets. Retries keep the same timeout and test expectation unless overridden. They select only non-passing suites from the latest run and record the parent ID. Changed configuration requires a fresh verification. Use the same worktree, config path and linked source for inspection and retries. `inspect` returns the saved outcome, not a new test result.

## Sandbox and limits

Linux only. Requires `/usr/bin/bwrap` with private user, network and PID namespaces and temporary overlays for Flutter. Tested with Bubblewrap 0.13.1. Restore locked packages separately. The runner does not invoke Pub, download packages, switch SDKs or modify checkouts. It uses the checked Flutter tools snapshot and Dart binary inside the declared FVM SDK. Flutter cache stamp writes stay in a temporary overlay. Dart tests run the restored test package directly. `--analyze` runs Dart analysis on `lib` and `test`.

The sandbox sees `/usr`, a disposable home, temporary storage, the selected SDK, hosted Pub cache, declared package inputs and the library sources of supported cached Git dependencies. Dart inputs include `lib`, `test`, optional `assets`, manifests, analysis options and restored package metadata. Local `dependencies` expose only their `lib` and `pubspec.yaml`. Symlinks, hidden files and common credential filenames within source inputs are rejected. Do not store secrets in inputs. Runtime paths inside the sandbox start at `/work`. Input hashes are computed before execution, not an immutable snapshot. Do not edit files concurrently.

Go supports a single self-contained package with an exact `$HOME/.local/share/mise/installs/go/<version>` SDK. Only root production `.go` files, selected `_test.go` files and module metadata are mounted. No nested packages, CGo, dependency downloads or toolchain switching. These checks are not a substitute for a full application build.

## Evidence

Each invocation creates a private directory under `~/.local/state/appweval/<checkout-key>/<run-id>/`. `run.json` journals progress and is replaced atomically. `summary.md` contains counts, durations, failure hints and retry instructions. Only structured counts, metadata and limited diagnostic hints are retained, never raw child output. An interrupted journal is not a pass. The CLI retains up to 20 runs per checkout/config key, prunes managed runs older than seven days on the next execution and protects recent files for an hour. Each report file is limited to 64 KiB. Child output is capped at 16 MiB per check.

`--timeout` is per suite, 1–900 seconds (default 120). Interrupts stop the sandbox and its descendants. Exit codes: 0 pass, 1 test or analysis failure, 2 blocked, skipped or invalid, 3 infrastructure error or timeout, 130 cancelled. A successful test process also needs a completion marker and at least one visible successful test. A required skip cannot pass. No device, live Appwrite or appwlocal connection is part of this workflow.
