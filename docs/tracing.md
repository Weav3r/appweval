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
- Invocation numbers and response outcomes from the current [JourneyFunction](../templates/flutter/journey_function.dart). Only this synthetic loopback transport adds `x-appweval-request: <run.id>.<number>`. It does not change any deployed client's headers.

`firstFailed` and `lastPassed` are **one-based positions** in the timeline. For the first failing test, they mark the first reported failed step or test end and the preceding successful step in that test. Later teardown and other tests do not replace it. Expected exceptions in a passing test do not make it a failed test. If a test catches a failure and later fails for another reason, inspect the sequence rather than assuming the first failure caused the final one. A timeout may leave only a started step. `unfinished`, `invalidMarkers` and `truncated` flag gaps. Trace metadata alone never determines test success.

A response with `link: echoed-id` matched the request token, including the run ID. `http-503` records a response status, not an assertion. `reply-error` means the token matched but processing the response failed. `unlinked` and `unconfirmed` do not establish a match. **A tap near a request is a timing observation**, not proof that it triggered the request. Do not attribute other logs, dashboard executions, queue records or worker output to it. The test can forge markers. Neither a trace nor an ID is an authorization credential.

## Reproduce a failure

In a disposable copy of the [synthetic function example](execution.md#debug-only-function-override), make the handler return `(status: 503, body: {'ready': false})` instead of success. Run with `--trace`. Expect a matched 503, a passed tap, a failed wait for the ready state, and successful teardown. Note the failed run ID. Restore the original handler and relaunch. The matched response should now be 200 and the wait should pass. Inspect both runs by ID. The second test deliberately exercises error handling, so do not confuse its expected refusal with the first test's response.

## Interactive Linux session

`journey list` shows `debugTarget` when `integration_test/foo_test.dart` has a sibling `foo_debug.dart`. Review both before launch. The companion has its own `main()` and runs instead of the test. It must set up its own synthetic state. Scenario prerequisites, assertions and teardown do **not** run.

For a working example, copy `function_debug.dart`, `journey_debug.dart`, `journey_capture.dart`, `function_test.dart`, `journey_actions.dart`, `journey_function.dart` and `journey_stages.dart` from `templates/flutter/` into the integration tests of a disposable Linux Flutter package. Use the package's existing offline configuration and installed dependencies. Run from the checkout:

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
- `status` reports the last observed `FlutterError.onError` category, or `ready` if none. It preserves the previous handler. It does not cover all isolate errors, and a reload does not clear it.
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

## Driver review and remaining limits

- **Linux:** the existing Flutter integration binding drives input and semantics, exposes pending exceptions and supports explicit widget capture. It works in the private desktop without a host management port. Route changes need a consumer assertion or observer; the binding does not infer navigation from a tap.
- **Dart MCP:** a sandboxed SDK 3.11.0 `initialize` and `tools/list` probe advertised launch, stop, runtime errors, widget inspection, Flutter driver, reload and restart. Discovery is not a working attach session. The server also offers unrelated project tools. Do not give the app a general MCP endpoint or retain protocol logs.
- **Flutter tooling:** `journey debug` uses the app ID from its own sandboxed `flutter run --machine`, one debug-only service extension, `LiveWidgetController`, hot reload and stop. No external attach, restart, raw daemon commands or service URIs. Inspection returns fixed categories only. Text is preset in test code. Only a separate successful journey can save an image.
- **Web and devices:** browser automation cannot inspect a native GTK window. Chrome, Android and iOS drivers have not been validated. No fallback to browser or widget tests is implied.

Interactive attach, live reload and cross-service tracing are not implemented by `--trace`.
