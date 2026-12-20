# Pilot baseline

Read-only inventory. Paths are relative to `~/Projects` unless noted. These are candidate focused checks after verifying the checkout, local SDK and restored dependencies. None ran here. Do not invoke FVM to download a missing SDK. Both `.fvm/flutter_sdk` links now resolve. The Flutter Git tags and bundled Dart versions were verified directly.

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

## Shared release gate

For each journey, prove an intentionally wrong expectation fails at the intended step, restore it and rerun. Require two clean runs and one in another worktree with independently verified teardown, no cross-run data and no manual intervention after provisioning. No pilot is approved for live execution.
