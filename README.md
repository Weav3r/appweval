# appweval

Offline tooling for checking Flutter and Appwrite worktrees. The Phase 0 prototype only identifies a Git checkout. A pass says nothing about SDK readiness, tests or a backend.

## Run locally

Use Linux, Git 2.56 at `/usr/bin/git` and standalone Dart 3.10.8 (tested versions). No pub restore, Flutter, credentials or services needed. Run from this repository. For the local prototype SDK, first run `export PATH="$PWD/.dart_tool/prototype/dart-sdk/bin:$PATH"` if present.

```sh
dart analyze
dart test/self_test.dart
dart test/cancel_probe.dart
dart bin/appweval.dart doctor --worktree ../simple_school_report --profile offline --json
```

`doctor` always prints one JSON object. Exit 0 means Git identity resolved, 2 means blocked or invalid arguments, 3 means Git unavailable. An unborn repository has no commit to identify. No profile other than `offline` is accepted.

To compare compiled execution:

```sh
mkdir -p .dart_tool
dart compile exe bin/appweval.dart -o .dart_tool/appweval
dart test/self_test.dart .dart_tool/appweval
dart compile exe test/cancel_probe.dart -o .dart_tool/cancel
.dart_tool/cancel
```

The self-test creates two temporary worktrees and a loopback-only HTTP fake. The probe terminates its own sleep process. Neither contacts a live service.

See [progress](PROGRESS.md), [pilot evidence](docs/pilots.md), [decisions](docs/decisions.md) and [safety](SECURITY.md). The [plan](IMPLEMENTATION_PLAN.md) describes future commands.
