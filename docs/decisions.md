# Design decisions

## 003. Reuse existing capabilities

If Flutter, Dart, Git, Appwrite CLI or appwlocal already provides the capability, appweval should consume it rather than reimplement it.

Git selects sources, development tools resolve dependencies and execute tests, the Appwrite CLI manages approved backend operations, and appwlocal builds and runs functions. appweval selects checks, enforces safety and ownership, coordinates the tools, verifies outcomes and reports evidence. If an existing operation would require credentials or execute code during offline discovery, use read-only metadata or report a blocker. Do not introduce a parallel runtime, build system or admin client.

## 001. Prototype runtime, not a distribution commitment

Use standalone Dart 3.10.8 and its standard library for the prototype. Keep distribution undecided. Phase 1 uses `package:yaml` from the existing local cache with a toolkit-only lockfile rather than writing a parser. Consumer dependencies are unchanged. This avoids resolving either pilot's dependency graph. The temporary Linux x64 SDK under `.dart_tool/prototype/` came from the official Dart archive and passed its SHA-256 check. No system or consumer SDK was changed.

The SDK occupies 563 MiB here. Source execution needs that runtime but needs no build. The compiled executable occupies 6.3 MiB and needs Git but no Dart installation at runtime. It requires a build per supported platform and architecture. Both passed the same JSON and exit-code tests. Both cancellation probes sent SIGTERM and observed child exit -15. Neither proves process-tree cleanup or interruption recovery. Only Linux x64 was tested.

Recommendation: use pinned source execution for development. Decide on binary distribution before installation work. The current Git path and signal tests are Linux-specific.

## 002. Keep Phase 0 offline

Use real temporary Git worktrees and a loopback fake for the small subset of appwlocal `GET /api/state` and Appwrite account responses under test. The fake distinguishes workspace and project IDs. It tests fixture behavior, not authentication or a production adapter. Keep function lifecycle with appwlocal. No live capability or policy override exists.
