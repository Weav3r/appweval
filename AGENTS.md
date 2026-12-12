# Working on appweval

Read PROGRESS.md and SECURITY.md first. Keep the toolkit independent of consumer packages. Reuse Git, project toolchains, existing tests and appwlocal rather than duplicating them. Keep business assertions in consumer tests.

Run the README offline checks and record evidence, blockers and the next gate in PROGRESS.md. A skipped or blocked check is not a pass. At the end of every phase, verify its exit criteria, mark only completed tasks in IMPLEMENTATION_PLAN.md, update PROGRESS.md, review the staged changes and make a local Git commit for that phase. Do not include unrelated work. Preserve existing changes. Ask before significant architecture choices, destructive operations, changing consumer repositories, publishing code or adding a remote. Never repair a worktree or change SDKs to bypass a failure.
