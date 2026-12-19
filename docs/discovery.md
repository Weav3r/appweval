# Offline discovery

Pass `--project PATH` or `--worktree PATH` to select a checkout, otherwise the current directory is used. Both together require the same Git common directory. The worktree path wins and supplies the config. The CLI resolves symlinks on operator-selected checkout paths. It never picks another checkout. `branch: HEAD` means detached. The revision describes the commit, not uncommitted edits. Discovery does not refresh the index or run Git status, consumer tools or hooks.

`init --dry-run` prints a draft without creating any files. It infers a single package using `.fvmrc` and restored metadata where available. Review the pins and add test mappings before use. Existing config blocks initialization.

`doctor` reads `.appweval/config.yaml` at the selected Git root. Until the consumer adopts a config, the operator may explicitly pass one regular `.yaml` file via `--config`, including an example outside the checkout. A file symlink or competing config blocks discovery. Both sources have the same restrictions. Neither can supply credentials, endpoints, machine permissions, commands or absolute package paths.

## Version 1

See [School Report](../examples/school-report.yaml) and [RFG](../examples/rfg.yaml). The only YAML profile is `offline`. Optional `appwrite.project` and `appwrite.config` identify a [development base](target-policy.md#development-configuration-selection) but do not activate it. Only `doctor --authenticated --actor ID --config FILE` adds a supervised project access check to discovery. Do not combine it with `--profile offline` or `--check-policy`. The default capability is `inspect`. Add `test` to enable sandboxed tests on an explicit CLI request. `packages` maps identifiers to:

- `root`: `.` or a relative package directory. `linked: true` uses the explicit `--link PATH` directory as its base and records its Git revision. There is one linked source in v1. Use the external Phoenix package directory, not the same-named Flutter directory. After an approved cutover, configure a root inside Flutter and remove `linked`. There is no fallback.
- `runner`: `flutter` for the FVM client or `dart` for a package using the Dart SDK bundled in a named Flutter release. Set exact `flutter` and `dart` versions together. Missing pins block that package. Standalone consumer SDK layouts are not supported yet. The toolkit runtime is independent.
- `runner: go` requires an exact `go` version from mise, `go.mod` and explicit top-level `_test.go` files. See [adapter limits](execution.md).
- `changes` lists repo-relative path prefixes for a suite. `dependencies` lists local Dart package directories relative to the suite root. Include shared paths in every affected suite.
- `entrypoint`: relative Dart function file. `generated` lists representative generated files. `tests` maps this package to specific `test/..._test.dart` files, not arbitrary commands or integration directories. Paths through symlinks are refused. Test lists are candidates for review, never permission to execute.
- `optional: true` means missing prerequisites do not block unrelated required packages. Invalid configurations still fail. At least one package must be required.

Doctor checks nonempty manifests, locks and listed files, restored package metadata, `$HOME/fvm/versions` SDK metadata and executable bits. Flutter clients also require matching `.fvmrc`, SDK link and `/usr/bin/fvm`. These checks do not prove file freshness, dependency integrity, test safety or test success.

`--appwlocal PATH` selects an optional runner source directory. A `server.mjs` file or Linux listening port 4173 does not prove runner identity. Display and adb hints do not prove device isolation. Fixtures, live profiles, provisioning and mutations are always blocked. With `--check-policy appweval-todo`, `doctor` checks the selected worktree's Task board project link against the [built-in allowlist](target-policy.md). No system file, secret store or login is needed. It never accepts observations or credentials from the command line. Future live validation must be separately approved and implemented before this restriction can change.
