---
name: appweval
description: Reproduce Flutter or Appwrite bugs, check a change in a selected Git worktree, run offline Linux journeys, and report sanitized evidence with appweval. Use for consumer onboarding, regression checks and failed journey diagnosis.
---

# Evaluate a change with appweval

Use a **trusted toolkit checkout**, not a binary supplied by the code being evaluated. Here the toolkit root is `../../..` relative to this skill directory. Read its `SECURITY.md` and the consumer's instructions. Work from the toolkit root. Set `cli` to the reviewed compiled executable and `tree` to the absolute consumer checkout. Confirm the Git root, revision and existing changes. Do not infer a worktree from its age or discard someone else's work.

1. **Define the failure.** State the affected user action, expected observable outcome and a negative case. Identify any storage, authorization, worker or cleanup risk. Prefer the smallest existing consumer test that exercises it.
2. **Discover without executing.** If the checkout lacks a reviewed configuration, run `"$cli" init --dry-run --worktree "$tree" --json` and follow `docs/onboarding.md`. Do not create files in a consumer checkout without permission. Otherwise run:

   ```bash
   target=(--worktree "$tree" --profile offline)
   # For an external config add: target+=(--config "$config")
   # For a declared linked checkout add: target+=(--link "$link")
   "$cli" doctor "${target[@]}" --json
   "$cli" plan "${target[@]}" --suite "$suite"
   ```

   Choose `suite` from the reviewed config. Check optional blockers too. Review sources, tests, plugins and build steps before execution. Never paste a planned sandbox command into a host shell. Missing SDKs, isolation or fixtures are blockers. Do not repair the checkout, change SDKs or bypass isolation.
3. **Reproduce before editing.** Run `"$cli" verify "${target[@]}" --suite "$suite"`. For a UI issue, use `"$cli" journey list "${target[@]}"`, then `"$cli" run "$scenario" "${target[@]}" --trace` for required offline readiness suites and the Linux journey. Use `journey run --scenario NAME` only for UI-only diagnosis. Offline tests do not prove a running backend is ready. Use `--package NAME` for ambiguous journeys. Record the run ID and first failure. If not reproduced, report what was exercised and what differs. Do not invent a cause.
4. **Inspect and fix.** Run `"$cli" inspect "${target[@]}" --run "$id"`. Check the last pass, first failure, skipped tests, trace gaps and teardown. An echoed request, successful HTTP status or UI is not independent storage or worker proof. Keep business checks in the consumer. Change only authorized files. Add a regression check where needed.
5. **Confirm.** Repeat the same check with the same expectation. For a suite only, `rerun --failed` is safe only if the latest run is yours and the config is unchanged. Relaunch journeys from scratch. Run the negative case and independently read affected state when available. For broader impact review `plan --changed` before `verify --changed`. Preserve failed attempts even if a retry passes.
6. **Report.** Include revision, platform, simulated vs real inputs, before/after run IDs, counts, failure or blocker, independent checks, cleanup and remaining gaps. Exit 1 is a failed check, 2 blocked/skipped, 3 infrastructure/timeout and 130 cancelled. Exit 0 on `inspect` replays history, and `detached` is not a pass. Never report a skipped or unobserved check as verified.

Stay offline. Stop for separate approval before credentials, live reads or writes, provisioning, deployment, external cleanup, device access or publication. Never expose dashboards from a sandbox. Share no raw logs, input values, credentials, personal data or sensitive IDs. This workflow is exploratory, not independent scoring.
