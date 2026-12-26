# Synthetic function checks

Use a dedicated appwlocal process with one fresh workspace, a temporary home and a separate archive. Never use a shared dashboard. The API has neither authentication nor an atomic stop-by-run-ID operation. Only use a trusted instance under exclusive control. Do not edit its project, restart functions externally or share the archive during a run.

## Reproduce

Build `.dart_tool/appweval` using the README. With Node 22.16+ and `../appwlocal` (tested against `43a9e7c`):

```sh
node test/appwlocal_contract.mjs
node test/appwlocal_smoke.mjs
node test/appwlocal_smoke.mjs --board
```

The smoke harness prints the temporary loopback dashboard URL before running tests. Add `--follow` in an interactive terminal to pause at startup and again after the checks. Press Enter to continue. The first pause cancels after 120 seconds without confirmation. The review pause automatically proceeds to shutdown after 120 seconds. Observe only: do not start, stop, replay or modify the disposable workspace. The URL works on the development machine only.

The contract test injects dashboard faults. Both smoke commands start the real dashboard on an ephemeral loopback port and use its SQLite archive. They copy the reviewed example into a disposable workspace, assign a random function ID and simulate the Appwrite CLI, Docker and function responses. They do **not** execute Go or Dart function code. The harness stops its own dashboard and removes temporary files, including the archive.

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
