# Offline execution

## Offline evaluation sequence

`appweval run NAME` selects one discovered integration test or configured alias. Use `--package` for duplicate names. Add `readinessSuites` to a journey to require other packages' existing focused tests first. For example, in `examples/task-board.yaml` the Flutter package declares:

```yaml
journeys:
  board:
    test: integration_test/board_test.dart
    readinessSuites: [tasks]
```

`tasks` names the existing backend package, not a function ID or a command. Each suite must be distinct, have focused tests and differ from the journey package. Even an optional package becomes mandatory if selected. Omitting the list runs only the native test. `journey run` and `journey debug` still target the UI alone.

All packages must pass preflight before any test starts. Each suite gets a fresh sandbox and the scenario timeout **per check**. A failure, skip, timeout or cancellation prevents later execution. Trace and capture apply only to the UI. Existing `prerequisites`, `assertions` and `teardown` are consumer reports inside that test. They cannot pass a missing suite or establish an independent backend result.

`inspect --run ID` shows each phase, counts, failures and cleanup. Repeat with `run NAME` and the same checkout and config. Sandbox exit does not prove consumer teardown. No data or service carries over between sandboxes. This command cannot satisfy a requirement for a running Appwrite Function, provision fixtures or verify remote writes. Do not substitute offline tests for such requirements.

## Focused suites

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

## Linux Flutter journeys

`journey list` scans each configured Flutter package's `integration_test/` for regular `*_test.dart` files. It does not build, launch or write evidence. Names are relative paths without the suffix: `integration_test/auth/login_test.dart` becomes `auth/login`. A package can give the test a stable alias instead:

```yaml
version: 1
profiles: {offline: [inspect, test]}
packages:
  client:
    root: .
    runner: flutter
    flutter: 3.41.0
    dart: 3.11.0
    journeys:
      sign-in: integration_test/auth/login_test.dart
```

Use your installed SDK versions. `journey run --scenario sign-in --package client` selects one existing integration test file. All tests in that file run. Use `--config FILE` or the checkout's `.appweval/config.yaml`, and the same `--worktree` and `--link` choices as for `verify`. Aliases must resolve to distinct files. A duplicate scenario across packages requires `--package`. Ordinary `verify` does not run journeys.

The runner invokes the pinned Flutter tools with `test --no-pub --machine -d linux` inside Bubblewrap. It needs a restored `integration_test` dependency, a matching FVM Git SDK with cached Linux x64 engine and a Linux desktop runner. Install the native build dependencies separately: GTK 3 development files, CMake, Ninja, Clang, pkg-config, software GL and Sway with a headless backend. This path does not start an emulator or substitute widget tests.

Each run has a fresh home, private Wayland compositor, temporary Linux build directory and isolated network. The sandbox stages the standard Linux CMake files, runner sources, generated plugin registrations and optional `.flutter-plugins-dependencies`. It excludes existing build outputs and `linux/flutter/ephemeral`. The native build can read the SDK's Git HEAD, current ref or packed refs and index, not its Git config, hooks or object history. Review the integration test directory, native sources and plugin metadata before running. Host display sockets, operator sessions, arbitrary environment variables and live services are not forwarded. Projects requiring additional native inputs or external services may not run in this profile.

`--timeout` covers compilation, launch and tests. `inspect --last` shows the scenario, test path, input fingerprint, SDK pins, duration, counts and sanitized result. Add `--trace` to [record a bounded timeline](tracing.md). Use `inspect --run RUN_ID` for an earlier run in the same evidence directory. Repeat with `journey run`, not `rerun --failed`. A UI pass only establishes the selected test's result; it is not an independent backend assertion.

### Scenario checks and teardown

For a test that needs setup or cleanup, replace its path alias with a mapping under the Flutter package:

```yaml
journeys:
  select-item:
    test: integration_test/select_test.dart
    timeoutSeconds: 75
    actors:
      viewer: [open, select]
    prerequisites: [isolated, ready]
    assertions: [selected, unchanged]
    teardown: [release, empty]
```

`journey list` shows the names in order and the default deadline. `--timeout` overrides `timeoutSeconds` (1–900 seconds, default 120). A deadline alone requires no test changes. Each optional list accepts 1–16 distinct public labels matching `[a-z][a-z0-9_-]{0,31}`. Labels appear in the command and evidence. Never use account IDs, inputs or secrets.

`actors` maps up to 16 public role labels to the operations the scenario expects each role to be allowed to perform. The same label and list limits apply. `journey list` and saved checks show this map as `declaredActors`. It is a review aid: the runner does not sign in, grant or enforce permissions, or verify who performed an action. Keep authentication and negative access tests in consumer code. A declaration alone requires no helper.

If any of `prerequisites`, `assertions` or `teardown` is present, copy [journey_stages.dart](../templates/flutter/journey_stages.dart) into `integration_test/support/`. Import it and call `runJourney` once in one `testWidgets` callback in the file. Supply your own synchronous or asynchronous functions. They must throw on failure.

```dart
await runJourney(
  prerequisites: {'isolated': checkFreshStorage, 'ready': startApp},
  body: () => selectItem(tester),
  assertions: {'selected': checkSelection, 'unchanged': checkOriginalItem},
  teardown: {'release': releaseTestState, 'empty': checkEmptyStorage},
);
```

The helper checks names and order against the manifest before running callbacks. A failed prerequisite stops setup and skips the body. Assertions run in order after a successful body. The first failed assertion stops the remaining assertions, which stay `not-reported` under `checks[].stages.assertions`. After setup starts, the helper attempts all teardown callbacks in order, then rethrows the first failure. Make each cleanup safe after partial setup. A killed or hung process may never finish cleanup.

`inspect --last` reports `checks[].stages` separately from sandbox exit. Missing, duplicated, out-of-order or cross-test reports cannot turn a run green. A successful Flutter process with incomplete reports returns exit 3. An assertion failure still returns exit 1, even when teardown succeeds. `not-reported` means unknown. These are consumer claims, not permission checks, independent persistence evidence or proof of backend cleanup. The runner never executes commands from the manifest.

### Debug-only function override

Use this when a Flutter test needs an HTTP response without reaching a live function. Copy [journey_function.dart](../templates/flutter/journey_function.dart), [journey_request.dart](../templates/flutter/journey_request.dart), [function_test.dart](../templates/flutter/function_test.dart), [journey_actions.dart](../templates/flutter/journey_actions.dart) and [journey_stages.dart](../templates/flutter/journey_stages.dart) into `integration_test/`. Add the following under the package and run `appweval journey run --scenario function`:

```yaml
journeys:
  function:
    test: integration_test/function_test.dart
    prerequisites: [isolated]
    assertions: [invoked, management-blocked]
    teardown: [close]
```

For your own app, inject `function.invoke` into the existing test entry point instead of the normal function call. Keep the override in test code and leave production clients unchanged. The test supplies only synthetic JSON and a handler:

```dart
final function = await JourneyFunction.start((input) async {
  return (status: 200, body: {'ready': true});
});
try {
  await launchTestApp(invoke: function.invoke);
  // Exercise the UI and assert the result before closing the listener.
} finally {
  await function.close();
}
```

Each instance binds an ephemeral IPv4 loopback port in the Linux journey's private network namespace. Only `POST /invoke` accepts JSON. The helper refuses other routes, queries, cookies, authorization and Appwrite headers. Its client accepts no custom URL or headers, uses no proxy, follows no redirects and performs no automatic retries. JSON requests and responses are limited to 64 KiB each. The ten-second client deadline does not cancel work already started by the handler. Use synthetic, side-effect-free handlers only.

The helper refuses profile and product builds. The `APPWEVAL_DART` environment marker prevents accidental standalone use; Bubblewrap, not the marker, isolates the test. Do not set the marker yourself to start a listener. This is a simulated function, not a proxy to appwlocal, a substitute for `JourneyTarget` or permission to use live resources. No runtime, dashboard or management port is forwarded. Android and physical devices are not supported.

### Check the app target before an action

Copy [journey_target.dart](../templates/flutter/journey_target.dart) into your test support directory. `JourneyTarget` compares the settings actually used by the app with independently reviewed expectations. It runs in the consumer test. It cannot authorize network access or replace [operator verification](target-policy.md). Ordinary journeys still run offline. Use synthetic observations in the sandbox.

```dart
final target = JourneyTarget(
  expected: (endpoint: reviewedEndpoint, project: reviewedProject),
  databaseId: reviewedDatabase,
  functionId: reviewedFunction,
  session: (actor: expectedActor, tenant: expectedTenant),
  bindings: readCurrentClients,
  readSession: readCurrentSession,
);
await runJourney(
  prerequisites: {'aligned': target.check},
  body: () async {
    await navigateToForm();
    await target.check(); // Recheck after navigation, before submitting.
    await ui.tap(submitButton);
  },
);
```

Declare `prerequisites: [aligned]` in the scenario. Do not derive both sides of the comparison from the same configuration. `readCurrentClients` must synchronously return `JourneyBindings` from the active account, database and optional function clients, including the database ID and effective execution URL. For a direct Appwrite execution, the URL must be exactly `<endpoint>/functions/<functionId>/executions`. Omit `functionId` and return `function: null` if no function participates. Custom gateways and management URLs are not supported.

`readCurrentSession` must return a fresh `JourneySession` for the current user and tenant or `null` if unauthenticated. Do not substitute the CLI operator, cached profile or a session token. Client mismatches stop the check before that callback. The helper checks bindings again after the read and waits up to ten seconds. A timeout does not cancel the underlying read, so keep it read-only. Uncaught failures produce fixed categories such as `Journey target check failed: tenant` without copying identifiers. A match does not prove server-side permissions, active deployment, worker identity or that the target cannot change after the check.

### Expired session, wrong actor and denied action

Copy [access_test.dart](../templates/flutter/access_test.dart), [journey_actions.dart](../templates/flutter/journey_actions.dart) and [journey_stages.dart](../templates/flutter/journey_stages.dart) together into `integration_test/`. Add this entry to the Flutter package's `journeys` mapping and run `appweval journey run --scenario access`:

```yaml
journeys:
  access:
    test: integration_test/access_test.dart
    assertions: [expired, wrong-actor, denied, allowed]
    teardown: [close]
```

The test submits through a Flutter button. A synthetic HTTP peer on private loopback counts identity reads, write requests and state changes separately from the displayed result.

- `expired`: the session expires after the identity read. The submission receives HTTP 401. The client must request sign-in without replaying the write.
- `wrong-actor`: the identity read returns a different account. No write request may reach the peer, even if that account could write.
- `denied`: the expected account receives HTTP 403. The UI must distinguish denial from expiry and the peer must record no change.
- `allowed`: a permitted submission must return HTTP 204 and change state exactly once.

`inspect --last` reports each check and the `close` teardown. To test the guard in a disposable copy, increment `changes` in the peer's forbidden branch without changing the response. The denial message still appears, but `denied` must fail. The peer models session state without credentials. It does not verify real authentication, tenant isolation or Appwrite permissions. Keep those checks in the consumer and independently verify backend results.

### Layout overflow and outage controls

Copy [layout_test.dart](../templates/flutter/layout_test.dart), [outage_test.dart](../templates/flutter/outage_test.dart), [journey_actions.dart](../templates/flutter/journey_actions.dart) and [journey_stages.dart](../templates/flutter/journey_stages.dart) together into a restored Flutter package's `integration_test/`. Add this entry under its `journeys` mapping to require the outage reports. The layout test uses its discovered name.

```yaml
journeys:
  outage:
    test: integration_test/outage_test.dart
    prerequisites: [offline]
    assertions: [recovered, single-retry]
    teardown: [close]
```

- `appweval journey run --scenario layout` deliberately overflows an 80-pixel row. The helper must report `layout-overflow` even though the target exists. The test then uses `Flexible` and verifies the corrected width. Only this control expects an overflow. Leave `JourneyFailure` uncaught in ordinary tests. The diagnostic recognizes Flutter's `RenderFlex` overflow, not every form of clipping.
- `appweval journey run --scenario outage` makes a real HTTP request to a closed loopback port inside the sandbox. It checks that the UI offers retry, starts the listener on the same port and taps retry. The server holds the response until a second tap on the disabled control. Recovery requires two attempts in total and exactly one request reaching the server. Teardown closes the client and listener even after failure. This exercises connection refusal, not a live service or device connectivity.

For a negative control in a disposable copy, close the listener immediately before the retry tap. The bounded request wait should fail, both assertions should stay `not-reported` and `close` should still pass. The toolkit does not replay actions automatically. Use your consumer's own state and duplicate-write checks when adapting this pattern.

### Check local persistence from a fresh process

A screen can show the right value even if a write failed. Use a named assertion to start a separate Dart VM that opens the stored data without the widget tree, controller or application cache. This checks local persistence inside one Linux journey. It does not establish a new authenticated session, prove a backend write or preserve storage between runs.

For a runnable example, copy these files from `templates/flutter/` into a restored Flutter package's `integration_test/` directory, preserving the `readback/` subdirectory:

- [selection_test.dart](../templates/flutter/selection_test.dart) and [readback/selection.dart](../templates/flutter/readback/selection.dart)
- [journey_stages.dart](../templates/flutter/journey_stages.dart) and [journey_readback.dart](../templates/flutter/journey_readback.dart)

```yaml
journeys:
  selection:
    test: integration_test/selection_test.dart
    prerequisites: [fresh]
    assertions: [visible, persisted]
    teardown: [release, empty]
```

Run `appweval journey run --scenario selection`. The reader must reject the missing file before the tap. After the write, it checks the saved selection and that the writer has a different process ID. In a disposable copy, replace `pending = save();` with `pending = Future<void>.value();` to reproduce a missing write. `visible` should pass, `persisted` should fail and teardown should still run.

For your own test, call `expectReadback('selection')` after awaiting the write. Replace `integration_test/readback/selection.dart` with a reviewed, plain Dart script that calls `reportReadback` with a boolean check. Use an independent decoder or fresh storage client. Reader names match `[a-z][a-z0-9_]{0,31}`. The helper uses the pinned SDK inside the sandbox, an empty input stream and a minimal environment with the same disposable home. It accepts only an exact confirmation, silent stderr and exit 0. Other output is discarded. The default reader timeout is 10 seconds (maximum 60); the journey deadline still applies.

The reader shares the test's filesystem and privileges. It is consumer code, not a trusted verifier or a read-only security boundary. Keep it free of credentials and side effects. No script path or command comes from the manifest.

### Opt-in synthetic widget screenshots

Capture is off by default. Review the test and its data first. Only use this on a trusted synthetic screen, never on sign-in, profile, personal or production data. The helper cannot tell whether text or custom painting contains secrets. The test can also supply arbitrary pixels. If unsure, leave capture off.

Copy [journey_capture.dart](../templates/flutter/journey_capture.dart) into `integration_test/support/` and import it in the test. Give a small `RepaintBoundary` around the reviewed widget a dedicated key. Call the helper once after painting it, at the intended point in the journey:

```dart
await tester.pumpWidget(const Center(
  child: RepaintBoundary(
    key: ValueKey<String>('appweval:badge'),
    child: SizedBox(width: 120, height: 48,
      child: ColoredBox(color: Color(0xff237848))),
  ),
));
await captureSynthetic('badge');
```

```sh
appweval journey run --scenario example --capture-synthetic badge
appweval inspect --last
```

Use a public name matching `[a-z][a-z0-9_-]{0,31}`. Only a matching CLI request activates the helper. Neither YAML nor the suggested repeat command enables it. No desktop capture, automatic failure screenshot or host display access is involved. The helper rejects ambiguous boundaries, oversized widgets, editable fields, `Image`, `RawImage`, `Texture` and `PlatformViewLink` descendants. These checks are safeguards, not redaction.

The runner accepts one complete, ordered raster from one visible test. A missing or malformed capture cannot turn an otherwise successful run green. It saves a PNG only if the journey passes. The runner flattens transparency onto white and writes a new RGB image without child-supplied file metadata. The limit is 640 × 480 pixels at pixel ratio 1 and 1 MiB. `checks[].screenshot` records dimensions, byte count, SHA-256 and the filename `synthetic.png` under the private run directory. Inspect locally. Treat the image as sensitive; it follows normal run expiry. It is neither published nor proof of persistence.

### Optional Flutter actions

Copy [journey_actions.dart](../templates/flutter/journey_actions.dart) into your Flutter project's `integration_test/support/`. Import it from an existing `testWidgets` test with `import 'support/journey_actions.dart';`. It uses `flutter_test` only. No runner dependency, special account or application changes are required. For a standalone widget check, put the helper and [its test](../templates/flutter/journey_actions_test.dart) together under `test/` and run `flutter test --no-pub test/journey_actions_test.dart` with the project's pinned SDK.

```dart
final ui = JourneyActions(tester, timeout: const Duration(seconds: 5));
await ui.enterText(find.byKey(const Key('account')), syntheticAccount);
await ui.tap(find.bySemanticsLabel('Continue'));
await ui.waitGone(find.byKey(const Key('loading')));
await ui.waitFor(find.byKey(const Key('results')));
await ui.scrollTo(find.text('Target'), viewport: find.byKey(const Key('list')));
await ui.tap(find.text('Target'));
await ui.waitUntil(() => selectionConfirmed);
```

Keep selectors, sign-in flows and business assertions in the consumer. `waitFor` requires one match, `waitGone` requires none, and `waitUntil` polls a synchronous condition. Taps and input require a unique, hit-testable target. Text entry sends the value once and checks the `EditableText` controller. For a formatter or a field that disappears, provide `accepted: () => ...` to check the consumer's own state. Scrolling drags only the specified viewport; pass `drag: const Offset(0, 200)` to reverse direction.

Each step polls on the Flutter test clock for up to 10 seconds by default (configurable up to 60 seconds). It does not wait for every animation to settle. The outer journey timeout still covers an unresponsive app or a hung gesture. Unhandled `JourneyFailure` messages contain only the step number, action and state. The runner recognizes these fixed categories for the first failed test, for example `UI step 2 (input): not-accepted`. It does not store widget labels, entered values or exception text. Treat these hints as test diagnostics, not proof of authorization.

## Sandbox and limits

Linux only. Requires `/usr/bin/bwrap` with private user, network and PID namespaces and temporary overlays for Flutter. Tested with Bubblewrap 0.13.1. Restore locked packages separately. The runner does not invoke Pub, download packages, switch SDKs or modify checkouts. It uses the checked Flutter tools snapshot and Dart binary inside the declared FVM SDK. Flutter cache stamp writes stay in a temporary overlay. Dart tests run the restored test package directly. `--analyze` runs Dart analysis on `lib` and `test`.

The sandbox sees `/usr`, a disposable home, temporary storage, the selected SDK, hosted Pub cache, declared package inputs and the library sources of supported cached Git dependencies. Dart inputs include `lib`, `test`, optional `assets`, manifests, analysis options and restored package metadata. Local `dependencies` expose only their `lib` and `pubspec.yaml`. Symlinks, hidden files and common credential filenames within source inputs are rejected. Do not store secrets in inputs. Runtime paths inside the sandbox start at `/work`. Input hashes are computed before execution, not an immutable snapshot. Do not edit files concurrently.

Go supports a single self-contained package with an exact `$HOME/.local/share/mise/installs/go/<version>` SDK. Only root production `.go` files, selected `_test.go` files and module metadata are mounted. No nested packages, CGo, dependency downloads or toolchain switching. These checks are not a substitute for a full application build.

## Evidence

Each invocation creates a private directory under `~/.local/state/appweval/<checkout-key>/<run-id>/`. `run.json` journals progress and is replaced atomically. `summary.md` contains counts, durations, failure hints and retry instructions. Reports retain structured counts, metadata and limited diagnostic hints, never raw child output. An explicitly requested [synthetic screenshot](#opt-in-synthetic-widget-screenshots) is stored separately. An interrupted journal is not a pass. The CLI retains up to 20 runs per checkout/config key, prunes managed runs older than seven days on the next execution and protects recent files for an hour. Each report file is limited to 64 KiB. Child output is capped at 16 MiB per check.

`--timeout` is per suite, 1–900 seconds (default 120). Interrupts stop the sandbox and its descendants. Exit codes: 0 pass, 1 test or analysis failure, 2 blocked, skipped or invalid, 3 infrastructure error or timeout, 130 cancelled. A successful test process also needs a completion marker and at least one visible successful test. A required skip cannot pass. Ordinary verification uses no device. Linux journeys use the sandbox desktop only. Neither workflow connects to live Appwrite or appwlocal.
