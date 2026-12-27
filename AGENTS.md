# Working on appweval

**Core tenet:** If Flutter, Dart, Git, Appwrite CLI or appwlocal already provides the capability, appweval should consume it rather than reimplement it. Before adding a subsystem, identify the existing tool and the smallest integration needed for evaluation.

Local function execution is a settled design decision. Use appweval’s existing appwlocal HTTP adapter. For standard starts, appwlocal calls `appwrite run functions`. Do not propose a second runner or a direct CLI fallback. Revisit only if a concrete requirement cannot be met through the existing API.

When starting a function on a reviewed host-accessible appwlocal dashboard, open its validated loopback origin in the user's browser with `xdg-open` so they can follow the run. Open once per dashboard session. Never expose a sandbox dashboard, forward a port or start an extra service for this. If opening fails, tell the user.

Read PROGRESS.md and SECURITY.md first. Keep the toolkit independent of consumer packages. Reuse Git, project toolchains, existing tests and appwlocal rather than duplicating them. Use the existing Appwrite CLI and reviewed project workflows for resource deployment, fixtures, backend verification and cleanup. Never add a project-specific host service or run provisioning or deployment as part of normal verification. Keep business assertions in consumer tests.

Run the README offline checks and record evidence, blockers and the next gate in PROGRESS.md. A skipped or blocked check is not a pass. At the end of every phase, verify its exit criteria, mark only completed tasks in IMPLEMENTATION_PLAN.md, update PROGRESS.md, review the staged changes and make a local Git commit for that phase. Do not include unrelated work. Preserve existing changes. Ask before significant architecture choices, destructive operations, changing consumer repositories, publishing code or adding a remote. Never repair a worktree or change SDKs to bypass a failure.
