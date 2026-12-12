# Safety policy

Only offline Git and package diagnostics and synthetic toolkit tests are supported. The trusted permission ceiling is fixed at offline inspection. Neither a checked-in config nor an operator-supplied example can widen it. No production access, live requests, credentials, provisioning, schema changes, deployment, fixture operations or consumer test execution. Do not read saved sessions. Do not import, modify or deploy RFG's `api_config/appwrite.json`.

A checkout cannot authorize a target. Localhost, a dev label and a matching function name do not establish isolation. Future live work needs operator approval and independent verification of endpoint, dedicated project and all participating clients. Writes also require confirmed database, tenant, actor, runtime and operation. Block unknown or inconsistent targets.

Worktrees are not sandboxes. Run only trusted toolkit code. Git discovery strips inherited Git settings, disables lazy fetching and hooks, and does not run consumer scripts. It is not a sandbox for hostile Git repositories. Keep paths and revisions private. Do not commit logs, screenshots, tokens, dumps or personal data. Report suspected exposure privately to the operator with sanitized reproduction steps. Stop before cleanup if ownership is uncertain.
