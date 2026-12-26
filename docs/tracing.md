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

## Driver review and remaining limits

- **Linux:** the existing Flutter integration binding drives input and semantics, exposes pending exceptions and supports explicit widget capture. It works in the private desktop without a host management port. Route changes need a consumer assertion or observer; the binding does not infer navigation from a tap.
- **Dart MCP:** a sandboxed SDK 3.11.0 `initialize` and `tools/list` probe advertised launch, stop, runtime errors, widget inspection, Flutter driver, reload and restart. Discovery is not a working attach session. The server also offers unrelated project tools. Do not give the app a general MCP endpoint or retain protocol logs.
- **VM service and Flutter tooling:** the installed SDK has isolate inspection, reload and attach APIs. A service URI can confer debugger access. Do not accept arbitrary URIs or expose one in reports. A future interactive session must limit access to its own sandbox, handle teardown and confirm any reload fix with a clean launch.
- **Web and devices:** browser automation cannot inspect a native GTK window. Chrome, Android and iOS drivers have not been validated. No fallback to browser or widget tests is implied.

Interactive attach, live reload and cross-service tracing are not implemented by `--trace`.
