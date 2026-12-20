# Pilot baseline

Historical baseline. For newer revisions and integration blockers, see the [fixture review](#phase-4-fixture-review). Paths are relative to `~/Projects` unless noted. These are candidate focused checks after verifying the checkout, local SDK and restored dependencies. None ran here. Do not invoke FVM to download a missing SDK. Both `.fvm/flutter_sdk` links now resolve. The Flutter Git tags and bundled Dart versions were verified directly.

## School Report

`simple_school_report` resolves to `main` at `a06e0b14f340b9cfafe92eaa0acd65fc784a77c9`. `.fvmrc` pins Flutter 3.41.0. Root `pubspec.yaml` requires Dart >=3.8.0 <4.0.0. Preserve `pubspec.lock`, generated `*.g.dart` and `*.freezed.dart`, and local `packages/appwrite_cursor_pagination`.

From the app root:

```sh
fvm flutter test --no-pub test/features/students/presentation/student_form_id_policy_test.dart test/features/org_settings/data/org_settings_student_id_policy_test.dart
```

`appw_functions/school_functions/phoenix` belongs to the Git root `appw_functions/school_functions` at `350fe708fd776d35f230414a6e76aca8ca2a506b`. Separate Dart ^3.5.0 package with lockfile, `generated/dart-client/` and vendored `report_generation_core` and `appwrite_cursor_pagination`. Review individual tests under `test/core` and `test/services` before selecting `dart test <file>` from Phoenix. Installed backend SDK and vendor parity unverified.

`docs/integration_test_contract.md`, `tool/it_prepare.dart` and `test/integration/` describe schema and fixture writes. An empty project allowlist bypasses the project check. Neither gateway nor pipeline org creation proves worker completion. `oci_appwrite/local` and Flutter's `appwrite/school_functions/` overlap. Resolve exact entrypoints before use. Leave promotion processing off and dry-run only. Never use the fixed-target CTS writer.

`docs/readable_class_summary_warnings_test_results.md` records a fixed overflow and unresolved healthy-state prerequisites. `integration_test/cts_readable_warnings_matrix_test.dart` needs external fixtures and a login. Leave those records alone. Current student-policy failures unknown.

**Proposed acceptance:** enroll a synthetic student without an ID under automatic policy. Independently read the assigned ID and match it to the reopened read-only form. Under manual policy check optional input and verify a blank edit preserves the stored ID. A member of a second org must not read the student. Existing widget and settings tests alone cannot prove persistence or denial.

## RFG

`rfg_app/.worktrees/care-note-read-reuse` resolves to `feature/care-note-read-reuse` at `4fbe4d5` on recheck. Do not substitute a checkout. Respect `AGENTS.md` and `.fvmrc`: Flutter 3.50.0 for the client, separate Dart 3.5.3 from Flutter 3.24.3 for functions. Both toolchains are accessible. Keep generated `*.g.dart`, `*.freezed.dart` and `lib/utils/r.dart` intact.

From the client root, then from `api_config/functions/awr_func` respectively:

```sh
fvm flutter test --no-pub test/attendance_confirmation_filter_test.dart test/attendance_vote_submission_gate_test.dart
$HOME/fvm/versions/3.24.3/bin/dart test test/attendance/attendance_confirmation_router_test.dart test/attendance/attendance_helpers_test.dart
```

`main` and `awr_func` handle requests, `users_parity` handles events. Check shared changes under `api_config/functions/shared/`. Locks observed at root, `awr_func` and `users_parity`, not `main`. `.handoff/care-dev-activation.md` records earlier passes. Two ignored `awr_func` logs report 107 passed / 2 failed and 2,087 passed / 1 failed respectively. Neither identifies a verified current regression. Current results and failure causes remain unknown.

Review `scripts/build_dev_apk.sh`, `.handoff/care-dev-sample-fixtures.md` and `api_config/dev_verification/CARE_APP_TEST_BOOTSTRAP.md` before any fixture or build work. The dev APK script uses debug signing for an arm64 release build. Existing Care accounts, grants and records are not disposable fixtures. Never inspect `api_config/appwrite.json`. A dev build flag does not verify the direct database or function target. Do not reuse stored credentials or allow external messages.

**Proposed acceptance:** confirm attendance through Flutter for an eligible member in an open window. Independently verify one stored confirmation, reopen and retry, then verify the count is still one. Deny access from a second assembly. Show a visible rejection for a closed window or ineligible member and verify no write. Existing filtering, submission-gate and router tests do not prove this journey.

### Deferred RFG issue: attendance suggestions after the Flutter SDK upgrade

The Linux pilot exercised swipe voting, not the proposed confirmation window above. The function returned five valid candidates, but the unmodified screen showed no cards. In `lib/features/dashboard/presentation/attendance/`, `repository/attendance_repo.dart` returns `document.data`. `AttendanceVotingNotifier.build()` in `controller/attendance_controller.dart` then reads `item['data']` again and throws `AttendanceRequestException` because the profile fields are already at the top level.

RFG commit `50d764f` upgraded the Flutter `appwrite` package from 13.0.0 to 20.3.3. In `lib/src/models/document.dart`, `Document.fromMap()` changed from `data: map` to `data: map["data"] ?? map`. For the same wrapped input, the newer SDK removes the wrapper. This explains the observed failure without establishing any change in Appwrite Server 1.8.x versus 1.9.x.

A disposable build accepted the unwrapped profiles and submitted five independently verified votes. The unmodified client remains blocked. Audit and fix affected controllers in RFG separately. Only attendance was confirmed. Do not add response normalization to appweval or count the patched run as an unmodified pass.

## Phase 4 fixture review

Read-only review of School Report `7970eb1`, linked School Functions `7fd6d55` plus the staged student changes, the isolated Phoenix safety worktree `5c19462`, and isolated RFG `bd6d778`. No consumer seeder or teardown was run. Neither pilot has an approved automated fixture adapter.

### RFG attendance

- `api_config/dev_verification/seed_dev_app_fixtures.py` is fixed to `rfg-dev/care-app-test`. It reuses three specific Care accounts, membership data and persistent sample rows. Its profile and ACL checks are useful references, but it does not create run-owned weighted candidates or retire attendance votes. Do not retarget the script, import its credentials or use its sample grants.
- `bootstrap_care_app_test.py` demonstrates intent/confirmation journaling and independent label and membership reads. It also provisions schema. `verify_care_dev.py` checks cleanup against owned IDs but uses a separate verification target and temporary elevated access. Neither is a normal verification command.
- For a future reviewed attendance workflow, borrow the verified schema, function and assembly. Bind each synthetic caller's account, unique label, profile, confirmed membership and exact role to its run. Keep candidate profiles image-free. Track immutable resource identities separately from expected weight changes. A run that can touch another run's candidate pool must not overlap it. Prove isolation with a second assembly before claiming cross-assembly denial.
- Stop the client, revoke and verify the owned sessions, and establish that no writer can still submit or finish a vote. Reconcile both vote and weight writes, including a saved vote with a failed weight update. Verify exact IDs, scope, links and permissions before removing owned memberships, votes, weights, profiles and accounts. Never delete the borrowed assembly. The [controller regression](#deferred-rfg-issue-attendance-suggestions-after-the-flutter-sdk-upgrade) still blocks an unmodified journey.

### School Report and Phoenix

- Select an approved development project and source revision first. The linked checkout's student-number allocator and changes in `phoenix/lib/schema_v2/handlers/create_student_handler.dart` were staged, not part of `7fd6d55`. Neither that commit nor the older safety worktree establishes what is deployed. Preserve the staged work.
- The linked `phoenix/test/integration/run/run_suite_harness.dart` can patch schema, verify a fixed account and reset a shared organization allowance. `seed/seed_primitives.dart` can update an account even after a create conflict. The isolated safety harness validates prerequisites instead. Do not assume those changes are present in the linked checkout. Neither harness establishes a Flutter caller session: the integration HTTP client supplies an admin key and an execution-user header.
- Reuse `x-test-run-id` for correlation, not ownership. The reviewed organization handler applies integration tags, but the student handler does not apply that helper. The gateway and pipeline suites create organizations, not student journeys. Account for Teams, memberships, allowances, class access, student rows, yearly counters and derived records. Never reset a borrowed counter or allowance. Require a disposable organization and independent ownership evidence for each resource.
- `cleanup/teardown_by_run_id.dart` scans tables by tag. Team cleanup and the harness fallback can delete by organization ID and skip errors. Do not wrap those deletions as verified cleanup. Require a fixed resource list, complete scoped inventory, worker guarantees and independent absence checks. Unknown or untagged writes stay pending.

### Short-lived identity decision

The [CLI session probe](fixtures.md#short-lived-actor-probe) ruled out passing a token from CLI 28.19.0 raw output directly to a client. For review: test client-side synthetic account registration and login using an in-memory random password in a trusted disposable runner, then verify the returned account independently with the CLI before assigning any membership. Do not enable registration, use shared login secrets or infer email verification. Confirm the selected pilot permits this flow first. Bind the session ID to the run, enforce a deadline, verify revocation independently and quarantine unknown sessions. Token expiry alone does not end an established session. This proposal is not authorization to create accounts.

## Shared release gate

For each journey, prove an intentionally wrong expectation fails at the intended step, restore it and rerun. Require two clean runs and one in another worktree with independently verified teardown, no cross-run data and no manual intervention after provisioning. No pilot is approved for live execution.
