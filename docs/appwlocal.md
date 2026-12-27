# Synthetic function checks

Use a dedicated appwlocal process with one fresh workspace, a temporary home and a separate archive. Never use a shared dashboard. The API has neither authentication nor an atomic stop-by-run-ID operation. Only use a trusted instance under exclusive control. Do not edit its project, restart functions externally or share the archive during a run.

## Approved local consumer functions

Use `--function ID` to select one exact Appwrite `$id` for the existing `status`, `up`, `invoke` and `down` commands. Without it, the original pinned examples retain their own admission rules. There is no direct CLI fallback. The standard appwlocal start delegates to the Appwrite CLI.

Use a fresh, reviewed, credential-free local export, not a live checkout or production manifest. Register it in the dedicated dashboard before use. Use a disposable environment with no saved session and independently restricted outbound access for the runner, CLI and containers. Keep the files and dashboard under exclusive operator control for the entire run. Do not use untrusted submissions. Do not strip an existing project's settings in place.

```bash
cli=.dart_tool/appweval
args=(--workspace /absolute/path/to/export --origin http://127.0.0.1:4173 --function reports)
"$cli" status "${args[@]}" --path /summary
# Stop here for independent operator review. Do not auto-approve status output.
"$cli" up "${args[@]}" --path /summary --approve-source "$REVIEWED_FINGERPRINT"
"$cli" invoke "${args[@]}" --path /summary --trace
"$cli" down "${args[@]}"
```

- The workspace is the manifest directory. It must contain exactly one of `appwrite.config.json` or `appwrite.json` with only an inline `functions` array. Several functions can be defined. Project bindings, includes and custom build commands are not supported for execution. Discovery and planning are broader than execution.
- The selected definition needs an ID, runtime, separate directory and existing entrypoint. Optional fields are name, timeout and commands (empty or `dart pub get`). Keep all source, vendored code and locks under that directory. No links, hidden inputs, credential files or prebuilt bundles. Limit: 4,096 files and 64 MiB. Use a fresh export without runner scratch files for startup.
- Review the manifest, dependencies, handler, read-only routes and isolation before approving the fingerprint shown by `status`. It binds the origin, canonical manifest path, manifest contents, function ID, exact GET route and source bytes. This is an explicit operator confirmation, not authentication, a filesystem lock or proof of the running image. Keep the same `--path` for status, startup and invocation. Changes require review again. Stop a confirmed owned runtime before rebuilding.
- Startup probes `GET /health`. Invocation defaults to `/health` or uses the approved simple GET path, without query parameters or payload. Both expect HTTP 200 with `ok` or a JSON object containing `"ok":true`. These checks establish response shape only. Consumer tests must verify business effects. No arbitrary body, secret headers or deployment are supported.
- An owned lease requires the original dashboard run and archived probe. Unknown ownership blocks further operations. If the manifest, source directory or archive becomes unavailable, inspect the dedicated instance rather than guessing ownership.

## Reproduce

Build `.dart_tool/appweval` using the README. With Node 22.16+ and `../appwlocal` (tested against `43a9e7c`):

```sh
node test/appwlocal_contract.mjs
node test/appwlocal_smoke.mjs
node test/appwlocal_smoke.mjs --board
node test/appwlocal_smoke.mjs --consumer
```

The smoke harness prints the temporary loopback dashboard URL before running tests. Add `--follow` in an interactive terminal to pause at startup and again after the checks. Press Enter to continue. The first pause cancels after 120 seconds without confirmation. The review pause automatically proceeds to shutdown after 120 seconds. Observe only: do not start, stop, replay or modify the disposable workspace. The URL works on the development machine only.

The contract test injects dashboard faults. The non-Docker smoke commands start the real dashboard on an ephemeral loopback port and use its SQLite archive. They copy the reviewed example into a disposable workspace, assign a random function ID and simulate the Appwrite CLI, Docker and function responses. They do **not** execute Go or Dart function code. The harness stops its own dashboard and removes temporary files, including the archive.

The separate `node test/appwlocal_smoke.mjs --docker` check uses the bundled Go function, Appwrite CLI 28.19.0 and a local Docker daemon instead of the fixture. Only run on an approved isolated host with outbound access controlled for both the CLI and containers. The harness supplies no saved login or project. It expects `appwrite` alongside Node, `/usr/bin/bwrap` and `/run/docker.sock`. Bubblewrap limits the CLI's filesystem view, not its network: the CLI checks the Docker-published port on host loopback. Docker builds can fetch Go dependencies. Appwlocal itself does not isolate outbound traffic. `node test/appwlocal_smoke.mjs --board --docker` runs the Task board function with Dart 3.11. It checks in-memory behavior, not Appwrite persistence. The Todo Docker harness compares the running container's image ID with the reviewed linux/amd64 image and confirms a single loopback binding on the reserved port. It rechecks container identity after the invocations and before stopping. This is not proof of outbound isolation or authorization to handle a server key.

## Optional public visibility check

`node test/appwlocal_smoke.mjs --board --docker --todo-read` stages a separately pinned entrypoint and explicitly contacts the real `appweval-todo` project. Use only with approval for that target. The operator harness asks the disposable dashboard to invoke `/public-visibility` and checks the execution against the owned run. This route is absent from the normal build and is not an `appweval invoke` option.

The function makes two unauthenticated HTTPS GETs to the fixed `todo` TablesDB, requesting at most one ID from each table. It refuses redirects and returns only whether both queries succeeded with zero visible rows. An empty table passes even if its permissions are wrong. This proves connectivity, not user isolation, write authorization, or runtime identity. No credentials, session creation, deployments or row writes are involved.

## Commands

For a manually prepared, exclusive instance use the origin it printed, not a guessed default. The workspace layout and accepted files are illustrated by `test/appwlocal_smoke.mjs`.

```sh
cli=.dart_tool/appweval
args=(--workspace "$PROJECT" --origin "$ORIGIN")
"$cli" status "${args[@]}"
"$cli" up "${args[@]}" --timeout 90
"$cli" invoke "${args[@]}"
"$cli" invoke "${args[@]}" --path /error  # Go only: expect exit 1
"$cli" down "${args[@]}"
```

`up` requests a fresh CLI run, polls startup and probes `/` (Go) or `/health` (Task board). If the TCP port opens before the handler is ready, the probe retries a dashboard 502 up to three times, recording `retryProbeIds`. Explicit invocations and function errors are never retried automatically. `invoke` defaults to `/` or a synthetic `POST /check`. Only fixed routes are accepted. No custom headers, request data, project IDs or build commands. The local entrypoint must match the pinned example; the dashboard does not independently expose it. Prebuilt bundles and unreviewed source or dependency changes are refused. A source pin is not proof of a Docker image or fetched dependency contents.

The JSON result separates dashboard `transportStatus`, `functionStatus` and `applicationPassed`. Exit 0 means the requested action succeeded, 1 a failed assertion or function response, 2 blocked and 3 infrastructure error or incomplete evidence. Use `executionId` with `/api/execution?id=...` on that archive only. Logs and response bodies are not copied. Direct app requests do not have these IDs.

A private registry under `~/.local/state/appweval/runtime` serializes actions and reserves function ID, canonical source, port and optional `--device` label across cooperating processes. `--port` requests a specific port. The device label reserves a name only; no device commands run. The CLI checks the probe's archive run, start time and port before invoking or stopping an owned function. It never adopts or restarts a borrowed service. After a timeout or lost dashboard, inspect the dedicated runner. Do not delete leases or stop anything on uncertain ownership. Once that same instance reports stopped, `down` can release the reservation.

## Trace a dedicated invocation

On the same owned synthetic instance, `"$cli" invoke "${args[@]}" --trace` generates a fresh `x-request-id`. It accepts no caller-supplied token. The report returns the generated `requestId` and `requestEcho: matched` only for an exact JSON `requestId` echo, otherwise `unverified`. The dashboard does not archive request headers. An absent echo is not a failed application assertion.

`archiveLink: execution-id` means the invocation's `executionId` resolved to a completed manual execution on the owned workspace, function and runtime with the expected method, path and function status. The archive's per-function `functionSequence` is not the execution ID. A mismatch blocks the link. HTTP 500 can be linked and still exits 1. Never attribute whole-run logs to an execution. Dashboard results are separate from [Flutter traces](tracing.md#follow-a-queued-request).
