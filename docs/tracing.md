# Debugging an offline Flutter journey

Run from the same checkout and configuration each time. `--trace` is opt-in and does not enable screenshots, network access, a debugger socket or a live profile.

```sh
appweval journey run --config project.yaml --scenario function --trace
appweval inspect --config project.yaml --last
# After a clean rerun, use the original run.id to revisit the failure:
appweval inspect --config project.yaml --run RUN_ID
```

`inspect` returns the original result and exit status, not a new test. The private run directory contains `run.json` and `summary.md`. Inspection does not extend [retention](execution.md#evidence). Use the same `--worktree` and `--link` if applicable. The checkout may have changed since execution. Compare the stored run revision and input fingerprints rather than assuming the current revision ran.

## Reading a timeline

`run.checks[].timeline.events` records up to 96 events in runner arrival order. Times are milliseconds from the start of that check, including build time, not request latencies. `test` is a local ordinal, not a test name. The runner accepts the following metadata:

- Test completions from the Flutter machine protocol. No template changes needed.
- Declared prerequisite, body, assertion and teardown results from [scenario checks](execution.md#scenario-checks-and-teardown). Arbitrary printed labels do not become stage names.
- UI step numbers, actions and outcomes from the current [JourneyActions](../templates/flutter/journey_actions.dart). Copy the updated helper into test support. The counter belongs to one helper instance; use a single instance per test.
- Invocation numbers and response outcomes from the current [JourneyFunction](../templates/flutter/journey_function.dart). The synthetic loopback transport adds `x-request-id: <run.id>.<number>` only when tracing. It does not change any deployed client's headers.
- `tapStep` records an explicit binding to a pending tap in the same test. A `worker` result with `link: consumer-matched-ids` records a consumer's receipt comparison for that numbered request, not operator verification.

`firstFailed` and `lastPassed` are **one-based positions** in the timeline. For the first failing test, they mark the first reported failed step or test end and the preceding successful step in that test. Later teardown and other tests do not replace it. Expected exceptions in a passing test do not make it a failed test. If a test catches a failure and later fails for another reason, inspect the sequence rather than assuming the first failure caused the final one. A timeout may leave only a started step. `unfinished`, `invalidMarkers` and `truncated` flag gaps. Trace metadata alone never determines test success.

A response with `link: echoed-id` matched the request token, including the run ID. `http-503` records a response status, not an assertion. `reply-error` means the token matched but processing the response failed. `unlinked` and `unconfirmed` do not establish a match. **A tap near a request is a timing observation**, not proof that it triggered the request. Do not attribute other logs, dashboard executions, queue records or worker output to it. The test can forge markers. Neither a trace nor an ID is an authorization credential.

## Reproduce a failure

In a disposable copy of the [synthetic function example](execution.md#debug-only-function-override), make the handler return `(status: 503, body: {'ready': false})` instead of success. Run with `--trace`. Expect a matched 503, a passed tap, a failed wait for the ready state, and successful teardown. Note the failed run ID. Restore the original handler and relaunch. The matched response should now be 200 and the wait should pass. Inspect both runs by ID. The second test deliberately exercises error handling, so do not confuse its expected refusal with the first test's response.

## Follow a queued request

Copy the function example and its helpers listed below, plus `worker_test.dart`, `journey_readback.dart` and `readback/worker.dart` into `integration_test/`. Preserve the `readback/` directory. In a disposable copy change the producer's `'version': 1` to `2` in `worker_test.dart`, leaving the worker unchanged. Execute `appweval journey run --scenario worker --trace`. Save the run ID, restore the producer version, repeat in a clean launch and compare with `appweval inspect --run RUN_ID`.

The tap dispatches request 1. The handler writes a queue record and another isolate consumes it. A fresh Dart VM reads the queue, execution, worker and optional output from disposable storage. The incompatible job yields `http-503`, `unsupported-version`, no output and a failed UI wait. Version 1 yields `http-200`, `completed`, matching output and a passing UI check. This exercises a local queue, not a deployed function or a dashboard archive.

For a reviewed test transport, create one [JourneyRequest](../templates/flutter/journey_request.dart) per attempt. Wire the same object to `tap(onDispatch: attempt.bindTap)` and the callback that issues the request. `JourneyFunction.invoke(trace: attempt)` handles begin and finish. With another transport, call `begin()` once, send only its non-null token as `x-request-id` and call `finish` with the actual response echo and status. Do not synthesize an echo. Without an explicit origin, no tap link is inferred. For deferred work started after the tap, omit the binding.

Before `join`, independently check the expected target, active run, actor and ownership. Require a unique execution, enqueue record and terminal result. Compare the invocation's execution ID and HTTP status to the execution read, the enqueue's execution ID and request token to the invocation, and the worker's token and job ID to the enqueue. The helper rejects disagreements and duplicate joins. Raw execution and job identifiers stay out of the journey timeline. With tracing disabled `join` emits nothing and performs no validation. Keep business assertions and independent checks in the test regardless of tracing. A shared filesystem or a consumer marker cannot establish independent backend trust.

[`invoke --trace`](appwlocal.md#trace-a-dedicated-invocation) checks one separately owned dashboard invocation. Never combine it with a Flutter request based on time, a matching status, or the fact they invoked the same function. The Flutter sandbox cannot reach the dashboard. No proxy or management-port forwarding is supported.

## Interactive Linux session

`journey list` shows `debugTarget` when `integration_test/foo_test.dart` has a sibling `foo_debug.dart`. Review both before launch. The companion has its own `main()` and runs instead of the test. It must set up its own synthetic state. Scenario prerequisites, assertions and teardown do **not** run.

For a working example, copy `function_debug.dart`, `journey_debug.dart`, `journey_capture.dart`, `function_test.dart`, `journey_actions.dart`, `journey_function.dart`, `journey_request.dart` and `journey_stages.dart` from `templates/flutter/` into the integration tests of a disposable Linux Flutter package. Use the package's existing offline configuration and installed dependencies. Run from the checkout:

```sh
appweval journey debug --scenario function --timeout 180
```

After `debug: status ready`, type one command per line. Agents can keep stdin open and read responses from stderr. Stdout carries the final JSON report only.

```text
inspect check
tap check
inspect ready
status
detach
```

- Register up to 64 public finder aliases with `registerJourneyDebug` before `runApp`. Use lowercase letters, digits, `_` or `-`, starting with a letter (32 characters maximum). `inspect` checks uniqueness and center hit testing. `tap` sends a gesture only to a unique hittable match. It does not wait for async work or prove the callback succeeded. Inspect again to check the effect.
- `status` reports the last framework error category or `root-isolate-error` from `PlatformDispatcher.onError`. It forwards errors to the previous handler and preserves its handling decision. `ready` means no error observed. Child isolate errors, errors intercepted by another zone and crashes before inspection may be missed. Reload does not clear the status.
- To try a repair, start with `_reply` returning 503 and `ready: false` in the disposable companion. Tap `check`, then `inspect failed`. Restore the 200 response and `ready: true` in the checkout. Type `reload`, then `tap failed` and `inspect ready`. Flutter can accept a reload without updating an existing closure or rerunning `main()`. Check the result and confirm with a fresh launch and `journey run --scenario function --trace`.
- `detach` or stdin EOF stops the owned app and exits the sandbox. Exit 0 and `detached` mean the session closed normally, **not** that any test passed. `inspect --run RUN_ID` shows `debugSteps` without target names. The revision and input fingerprint describe launch, not later edits. The session deadline includes compilation. Input is limited to 8 KiB and 63 commands plus detach.

### Check a form without logging its contents

Copy `form_debug.dart`, `form_test.dart`, `journey_actions.dart`, `journey_debug.dart` and `journey_capture.dart` from `templates/flutter/` into `integration_test/`. Start `appweval journey debug --scenario form`. Send these commands one at a time:

```text
route field
semantics field
semantics submit
boundary form
fill field
tap submit
route receipt
route submit
boundary receipt
detach
```

`route` checks the nearest modal route, not its name or arguments. Expect `current` for the field before submission and for the receipt after navigation. The submit finder includes offstage widgets so it can report `inactive` after the transition. Retry inspection if the next screen hasn't mounted yet. `semantics` briefly enables the semantics tree and reports a category such as `editable` or `button`, never labels or values.

`fill` takes one alias, **no text**. Register a nonempty synthetic value of at most 256 UTF-16 code units in the companion's `syntheticInputs`. Target the `EditableText` itself. The helper uses Flutter's editing API once and compares the controller value after a frame. `accepted` confirms that comparison only, not keyboard input, submission or persistence. Filters can yield `rejected`. Obscured, read-only, unfocusable, inactive and non-hittable fields cannot be filled.

`boundary` checks a name in the companion's `boundaries` set against the keyed `appweval:NAME` widget. It runs the same structural checks as capture without reading pixels. Expect `refused` for the form and `eligible` for the receipt. Eligibility cannot rule out sensitive text or custom painting. After human review, use a fresh `appweval journey run --scenario form --capture-synthetic receipt` for an image. Debug sessions never save screenshots.

### Poll one job

Copy `journey_poll.dart` with `worker_test.dart`. `pollJob` reads one job and expected generation, never submits work. Only `pending` and `retryable` schedule another read. The timeout includes in-flight reads. `JobPollError` exposes a fixed reason, read count and number of retryable responses, not backend exception text. A cancellation future stops observation and discards late responses. It cannot stop server work or abort the reader's own transport. Do not drain a shared queue on cancellation.

A successful poll verifies only the supplied receipt. The consumer must independently check the tenant, attempt and actual output. In the offline example the fresh reader matches both the job and request on the output. An HTTP 200 with an older output fails.

## Paired offline trace

`dart test/trace_path.dart CHECKOUT` runs a deliberate failure and a fresh successful launch. This is a dedicated Linux contract test, not a `journey run` option. Use a reviewed disposable Flutter checkout with offline `test`, a `client` package and exact copies of `trace_path_test.dart`, `journey_actions.dart` and `journey_request.dart` from `templates/flutter/` in `integration_test/`. Ordinary journeys have no paired channel.

Use trusted sources only. The test expects `../appwlocal` and two reviewed test executables built with the existing resolved consumer dependencies. For the isolated Phoenix `60dd2ee` and School Report `4fb162f` worktrees, from the toolkit root:

```sh
out=$PWD/.dart_tool
(cd "$out/phoenix-safety/phoenix" && dart compile exe test/support/trace_enqueue.dart -o "$out/trace-enqueue")
(cd "$out/school-worker/appwrite/school_functions/recompute_workers" && dart compile exe test/support/trace_worker.dart -o "$out/trace-worker")
node test/trace_backend.mjs self-test
dart test/trace_path.dart CHECKOUT
```

The Flutter sandbox and the backend sandbox have separate networks. Two disposable FIFOs carry one run-scoped request and a small reply. The backend accepts only `<run>.1`, selects the operation itself and starts a fresh appwlocal dashboard with a synthetic CLI. It checks the invocation against the archive, the Phoenix echo against a new enqueue audit and queue row, and the worker receipt against a fresh verifier process reading the captured claim and final fake-table snapshot. The dashboard stops before delivery. The runner checks backend stdout separately from Flutter markers. Never use untrusted fixture binaries or interpret a marker as backend proof.

Use `appweval inspect --worktree CHECKOUT --run ID` for either result. A 202 means enqueued. `checks[0].backend.settlement: unconfirmed` with `status-write-failed` means the summary exists but the job stayed running. The second launch removes the injected fault and requires terminal success and verified output. Each archive starts at execution 1. Only the run-scoped join identifies a request. This tests a synthetic handoff between fake stores, not deployed execution, durable attempt history or live worker fencing.

## Offline Flutter web smoke

From the toolkit root, run `dart test/web_smoke.dart` after restoring the pinned Task board dependencies. This optional check requires the installed Flutter 3.41.0 web cache, Node, Chromium and a matching ChromeDriver. It uses the example's package configuration, not its UI or backend. No new CLI platform flag is implied.

The test builds `templates/flutter/web_smoke.dart` with local web assets inside Bubblewrap. It starts a private static server and ChromeDriver on isolated loopback. Each viewport gets a fresh headless Chromium session and a browser debugging pipe, not an exposed debugger port. Browser pointer clicks exercise a centered Flutter button. Flutter reports its logical viewport and fixed state after rendering. The server independently counts requests: none before the click, one HTTP 503, then exactly one explicit retry returning 204. `dart test/web_smoke.dart --fail-retry` must fail at retry (exit 1). A build or driver failure is not that negative control.

This is a trusted synthetic fixture, not a driver for arbitrary worktrees. A 360×800 browser viewport is not an Android emulator. No user browser, login, host display, production endpoint or persistent browser profile is used.

## Driver review and remaining limits

- **Linux:** the existing Flutter integration binding drives input and semantics, exposes pending exceptions and supports explicit widget capture. It works in the private desktop without a host management port. Route changes need a consumer assertion or observer; the binding does not infer navigation from a tap.
- **Dart MCP:** a sandboxed SDK 3.11.0 `initialize` and `tools/list` probe advertised launch, stop, runtime errors, widget inspection, Flutter driver, reload and restart. Discovery is not a working attach session. The server also offers unrelated project tools. Do not give the app a general MCP endpoint or retain protocol logs.
- **Flutter tooling:** `journey debug` uses the app ID from its own sandboxed `flutter run --machine`, one debug-only service extension, `LiveWidgetController`, hot reload and stop. No external attach, restart, raw daemon commands or service URIs. Inspection returns fixed categories only. Text is preset in test code. Only a separate successful journey can save an image.
- **External attach:** rejected. A user-supplied service URI cannot establish app ownership or sandbox identity. The session uses the launch handshake only. `--attach`, `--service-uri` and `--device` are refused.
- **Web and devices:** the installed Chromium cannot inspect a native GTK window, and the Linux capture and function helpers depend on `dart:io`. The [web smoke](#offline-flutter-web-smoke) uses a separate browser-compatible entry point. Android would require a dedicated emulator and isolated device bridge; the installed SDK has no system image. iOS requires an appropriate Apple host. These are Phase 8 platform gates, not fallback drivers.

Interactive attach, live reload and cross-service tracing are not implemented by `--trace`.
