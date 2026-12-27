# First offline evaluation

From a trusted appweval checkout, follow the [offline setup](../README.md) and compile `dart compile exe bin/appweval.dart -o .dart_tool/appweval`. Use a reviewed checkout with existing tests and restored, pinned SDKs. No Appwrite login is needed.

Pi discovers [the project skill](../.agents/skills/appweval/SKILL.md) when project files are trusted in this repository. Use `/reload` after adding it. From a different project, start Pi with `pi --skill /absolute/path/to/appweval/.agents/skills/appweval`. Then try:

```text
/skill:appweval Check the offline sign-in regression in /absolute/path/to/worktree. Expect a denied login to leave storage unchanged. Report the baseline before editing.
```

## Bring a project

1. Run `.dart_tool/appweval init --dry-run --worktree "$tree" --json`. It discovers candidates without writing a configuration. Resolve ambiguous roots and linked repositories explicitly.
2. Review the [configuration rules](discovery.md) and existing tests. Put a version 1 config in a trusted location and pass `--config` or, with permission, use `.appweval/config.yaml` in the consumer. Start with `profiles: {offline: [inspect]}`. Declare exact SDK pairs, relative package roots, focused tests and shared change paths. Do not put secrets, fixture commands or authorization in YAML.
3. Run `doctor` with the same worktree and config. Review every selected suite, including optional ones. Add `test` alongside `inspect` only after reviewing the code that will run. Use the skill to plan, reproduce and verify. Keep scenario assertions, fake data and cleanup in the project.
4. For configuration upgrades keep the old config, review the version and changed paths, then compare `doctor`, `plan` and test selection before switching. Run a fresh baseline. Do not reuse a prior run as evidence for a new config.

## Practice without changing a consumer

After [restoring Task board](../examples/task_board/README.md), use Bash from the toolkit root. This exercises a deliberately wrong **test expectation**, not an application bug. No source edits are needed.

```bash
cli=$PWD/.dart_tool/appweval
target=(--worktree "$PWD" --config "$PWD/examples/task-board.yaml" --profile offline)
"$cli" doctor "${target[@]}" --json
"$cli" plan "${target[@]}" --suite board
"$cli" verify "${target[@]}" --suite board --dart-define EXPECTED_RECEIPTS=2
# Expect exit 1. Copy the failed run ID before retrying.
"$cli" inspect "${target[@]}" --last
# Only if that failure is still the latest run:
"$cli" rerun "${target[@]}" --failed --dart-define EXPECTED_RECEIPTS=1
```

The corrected expectation should pass and reference the first run as its parent. Use `inspect --run ID` with the same target to reopen either result. This is a Flutter widget check with synthetic storage. It does not verify a live deployment, native window or a third consumer.
