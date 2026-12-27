# Compare two offline submissions

Use `verify` or `journey run` to explore a checkout. Neither is a score. For a scored comparison, an operator chooses a trusted baseline, a narrow edit scope and mandatory checks **before** evaluating two submissions. `bin/compare.dart` runs the baseline and both commits together. It never checks out either submission.

## Reproduce the Task board comparison

From a trusted toolkit checkout with the locked toolkit and both example packages restored, the baseline Git objects available, Bubblewrap and the pinned FVM SDK installed:

```bash
bash test/compare.sh
```

This creates a private disposable Git repository under `.dart_tool/comparison.*/` with local object access to the original repository. Its `correct` branch preserves the baseline behaviour. `regressed` drops the simulated worker's receipt write. No refs in your checkout change. The script checks the comparison and rejection controls, leaving private reports and the synthetic repository in the printed directory. The script returns zero when the **expected regression is detected**. The comparison itself returns one. These are synthetic branches, not scores for two actual agents.

## Evaluate reviewed commits

Compile the evaluator from the trusted toolkit, not a candidate. Keep that executable and the selected policy outside candidate control. Record their digests before the run. Use a trusted, restored baseline checkout as the working directory, with both commits already present in its local object database. Do not run package restoration from either submission. Keep the SDK, hosted dependency cache and restored metadata trusted and unchanged throughout.

```bash
umask 077
out=$(mktemp -d "$PWD/.dart_tool/score.XXXXXXXX")
dart compile exe bin/compare.dart -o "$out/compare"
policy="$PWD/examples/task-board.score.json"
sha256sum "$out/compare" "$policy" > "$out/approved.sha256"
# From the trusted baseline repository root, with two full commit IDs:
"$out/compare" "$policy" "$commit_a" "$commit_b" > "$out/result.json"
```

Check `pins.evaluator` and `pins.policy` against the approved digests. Keep the report private. Exit 0 requires both candidates to pass every check. Exit 1 means a mandatory check failed. Exit 2 means the comparison was blocked or incomplete without a mandatory candidate failure. Exit 3 indicates staging cleanup failure. A missing or partial report is not a score. Review every check even when another failed.

## Policy and evidence

Start with `examples/task-board.score.json`. Version 1 supports Flutter widget and Dart tests using one exact Flutter revision and Dart version. The `baseline` commit pins all tests, fixtures, package manifests, lockfiles and original sources. `editable` names existing regular Dart files under a selected package's `lib/`. Do not include fixture code or acceptance helpers. A change anywhere else, deletion or symlink blocks the comparison. Inputs must be descendants of the baseline or the baseline itself. The two candidate IDs must differ.

Each named check declares a package root relative to the repository, runner, explicit test files and mandatory passing count. Local package dependencies are relative to that package. Only use reviewed synthetic fixtures that reset within each sandbox. Do not use live endpoints, sessions or devices. The restored `package_config.json` and optional `package_graph.json` come from the operator checkout. The criteria digest includes their contents, the policy, evaluator and SDK identifiers. It can differ across machines or rebuilds. Compare submissions in the same invocation, not by combining separate reports.

The baseline must pass first. For each candidate the report records the source revision, sandbox input fingerprints, counts, duration, outcome and cleanup. A failed check gets one fresh diagnostic retry. A passing retry sets `flaky` but never erases the failure. A wrong count, skipped test, timeout or incomplete protocol cannot pass. Sandbox exit confirms process cleanup only. Staged copies are removed separately on normal completion.

These tests run in the same process as the submitted library. Pinning prevents a branch from replacing the tests, but cannot stop malicious code from fabricating protocol events. Use only reviewed submissions on a restricted host. This is not an adversarial benchmark, an authenticated Appwrite run or a proof of persistent backend state.
