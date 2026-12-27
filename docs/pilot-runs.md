# Pilot runbooks

Run from the appweval checkout with a trusted build. These commands use restored dependencies and do not provision anything. A passing focused suite is not a passing journey. Inspect each run before starting another with the same configuration. Do not repair a worktree, change SDKs, or use a developer session to make a check pass.

```sh
cli=.dart_tool/appweval
```

## RFG: attendance voting

Use the isolated checkout, not the original worktree. At `bd6d778` the client lacks `.fvm/flutter_sdk` and has no discoverable integration test. The backend suite can run independently.

```sh
rfg=../rfg_app/.worktrees/appweval-rfg
cfg=examples/rfg.yaml
"$cli" doctor --worktree "$rfg" --config "$cfg"
"$cli" journey list --worktree "$rfg" --config "$cfg" --package client
# Independent offline check; does not clear any client blocker.
"$cli" verify --worktree "$rfg" --config "$cfg" --suite attendance
"$cli" inspect --last --worktree "$rfg" --config "$cfg"
```

The `attendance` suite exercises confirmation routing and helpers. It does not submit swipes. The [client parsing regression](pilots.md#deferred-rfg-issue-attendance-suggestions-after-the-flutter-sdk-upgrade) remains a separate consumer issue. Do not count a temporary patch or direct widget mount as an unmodified journey.

**Before a live run:** stop unless a reviewed consumer revision supplies a Linux integration test, a safe target selector and an approved disposable fixture workflow. The isolated build requires `RFG_APPWEVAL=true`; ordinary `journey run` is offline and does not select that build. Never launch the default production configuration. Use only the approved `appweval-rfg` link. Never inspect the legacy manifest. The [operator preflight](target-policy.md#operator-account-selection) checks the Console account and configured resources, not the active Flutter session or the function's runtime bindings. Verify the client, database, deployed function, caller, assembly and worker independently. Confirm push and unrelated features are disabled.

**Acceptance after approval:** use image-free [run-owned fixtures](pilots.md#rfg-attendance) with exclusive access to the candidate pool. Navigate from sign-in through the dashboard. Swipe both directions. Independently read the exact vote, UTC day, voter, candidate, assembly, ACL and weight delta. Retry a duplicate before reaching the cap: require HTTP 409, one vote and one increment. Check self, foreign-assembly and ineligible candidates separately before the cap so the daily limit cannot mask an eligibility bug. At five accepted votes, require the next eligible vote to return HTTP 422. Confirm visible refusal and no vote or weight changes for each rejected action.

**Teardown:** revoke owned sessions and stop writers. Reconcile both votes and weights before retiring only confirmed run-owned resources. Verify absence by exact ID and scoped inventory. Preserve the borrowed assembly, platform, schema and deployment. Stop on ambiguous ownership or a partial write.

## Phase 8 offline checks

School Report `417e690` on isolated `appweval/worker-trace` uses the existing healthy and missing-score fixtures. The worker test checks the persisted warning code. The Flutter suites under `test/features/summaries/` cover the matching readable text, stale evidence, outage and retry (`student_summary_page_test.dart`, `summary_diagnostics_widgets_test.dart`, `class_term_summary_controller_test.dart`, `summary_issue_catalogue_test.dart`). Run these as offline widget/controller tests, not as proof of a native journey or an authenticated session.

For the PDF probe, rebuild both [paired fixture binaries](tracing.md#paired-offline-trace) with the School Report worker from `417e690` and Phoenix `60dd2ee`. From the toolkit root:

```sh
bash .dart_tool/school-worker/tool/check_offline_summary_pdf.sh \
  "$HOME/fvm/versions/stable/bin/cache/dart-sdk" \
  "$PWD/.dart_tool/trace-enqueue" "$PWD/.dart_tool/trace-worker"
```

Use the reviewed Dart 3.11.1 SDK, cached locked packages, Bubblewrap and `pdftotext`. The probe polls a fake table for a current ranked summary, exercises report deferrals and runs the real Dart PDF template with synthetic data and in-memory storage. It checks the persisted report identity, file checksum and extracted text. No PDF is retained. This does not verify production template selection, bucket permissions or live delivery.

RFG `users_parity`: the four standalone Dart checks in `api_config/functions/users_parity/test` use simulated inputs. Duplicate repair is not an Appwrite redelivery. The existing `verify_care_repair_dev.py` workflow is restricted to `rfg-dev/care-verification`. Do not change the target or run the mutating path without separately reviewed authorization. The attendance target does not meet this prerequisite.

## School Report: student ID policy

```sh
school=../simple_school_report
phoenix=../appw_functions/school_functions/phoenix
cfg=examples/school-report.yaml
"$cli" doctor --worktree "$school" --config "$cfg" --link "$phoenix"
"$cli" journey list --worktree "$school" --config "$cfg" --package client
"$cli" verify --worktree "$school" --config "$cfg" --suite client
"$cli" inspect --last --worktree "$school" --config "$cfg"
```

At `7970eb1` the client suite covers the form and settings. Inspect the optional `phoenix` result even when doctor exits 0. The linked package lacks an exact SDK pair in the example configuration. Its staged student-number changes are not described by `7fd6d55` alone. Preserve them. The existing `linux_smoke` expects a saved session, and `cts_readable_warnings_matrix` needs unrelated fixtures. Neither tests student enrollment.

**Before a live run:** stop until an operator approves the development target, client and Phoenix revisions, deployment, synthetic actors and [fixture ownership and cleanup](pilots.md#school-report-and-phoenix). The sample has no Appwrite link. Do not use the schema-writing integration harness as setup, substitute the safety worktree or reset a shared allowance.

**Acceptance after approval:** use a disposable school, teacher, class and unrelated organization. Under automatic policy, enroll without entering an ID. Read the assigned value independently and compare it with the reopened read-only form. Under manual policy, test optional entry and verify a blank edit preserves an existing ID. Use an unrelated actor to check access denial. Check that refusals make no changes. In a disposable test, deliberately change one expectation, verify the failure occurs at that assertion, restore it and repeat.

**Teardown:** stop clients and workers, revoke owned sessions, inventory the student and derived records, counters, memberships, class access and teams. Remove only verified run-owned resources. Never infer ownership from an organization ID or run tag alone. Unverified leftovers block another run.

## Release evidence

For each pilot require two clean runs and a third from a different worktree, with no manual intervention after provisioning. Record revisions, SDKs, sanitized assertion outcomes, independent reads, cross-run isolation and confirmed cleanup for each run. Keep identifying values, raw responses and credentials out of reports. A blocked, skipped or partially cleaned run does not count.
