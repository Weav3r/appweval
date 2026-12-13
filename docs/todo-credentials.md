# Todo server credential handoff

**Status: storage and a read-only test consumer verified with a disposable value only.** No live consumer is installed. Do not issue a key just to test storage. Run `bash test/todo_key.sh` after compiling the toolkit instead. It creates a fresh Linux user, mount and network namespace with temporary `/etc`, `/var` and `/run`. It uses a test host encryption key and a random dummy value. It does not access the host credential store, Docker or Appwrite.

## Before issuing a key

1. Use an isolated operator-controlled machine. Do not run untrusted code, share Docker access with candidates or expose the dashboard. Docker access can confer host privileges. Restrict outbound connections independently; Bubblewrap around the CLI does not constrain containers.
2. Verify Test Org, project `appweval-todo`, database `todo`, both table IDs, the fixture operator and the participating runtimes. The [machine policy](target-policy.md#task-board-only) must be installed by an administrator, not generated from the checkout. `fixture preflight --todo` checks configuration only.
3. Review the trusted server before it receives any secret. It must restrict operations to the two approved tables, check actor and run ownership before writes, reject bulk deletion and redirects, fence jobs, and verify cleanup independently. No general request proxy. Never pass the secret to Flutter, appwlocal, Docker build arguments, a dashboard request, an agent, a Git worktree or logs.
4. Only when ready to run, the operator should create a short-lived, uniquely labeled server key in the verified project. Confirm that the installed Appwrite version offers **`rows.read` and `rows.write` only**. If not, stop rather than broadening privileges. Row scopes are project-wide; they do not constrain table, owner, run or bulk operations. A rows key cannot manage guest accounts. Test guest access with actual guest sessions, never with the privileged key.

## Offline handoff test

`test/todo_key.sh` simulates systemd delivery by decrypting the dummy envelope into a private credential file on temporary memory-backed storage. `test/todo_consumer.py` checks the policy and its digest, then makes two fixed single-row GETs to `test/todo_peer.py` over TLS on a Unix socket. It trusts only the ephemeral certificate for `todo-test.invalid`. It checks a completed task and its matching receipt against fixed synthetic ownership and permissions. The private network has no external interface. The simulated peer tests wrong identities, redirects, untrusted TLS, malformed and oversized responses. The consumer reports only an exit code.

`systemd-analyze verify` checks `test/appweval-todo-test.service` in the sandbox. The harness runs its exact `ExecStart` under a separate libseccomp filter that blocks non-Unix socket creation and `io_uring_setup`. Before opening the credential file, the reader checks for a loopback-only network and attempts to create IPv4 and IPv6 stream sockets. Either success blocks the run. The unfiltered negative control must exit without contacting the peer.

Never install these test programs. This checks the command under Bubblewrap and seccomp, not a systemd manager's enforcement of the unit, dynamic user or credential mounts. No live peer, authenticated guest or write is supported.

## Operator-only storage

The optional Linux helper `tools/seal-todo-key` is not an appweval command. It requires an existing systemd host encryption secret, `/run` on tmpfs, a private local terminal, and independently reviewed, root-owned installations of both the compiled `appweval` and `seal-todo-key` under `/usr/local/libexec/`. Do not execute a checkout as root. Keep the installed files and all parent directories non-writable by group or others. Use a clean environment without terminal recording.

The installed helper accepts no arguments. After checking the protected Todo policy it pipes the non-echoed prompt directly to `systemd-creds`. It checks the policy again and refuses changes or an existing destination. The resulting `/run/appweval-todo-rows.cred` is root-only ciphertext, bound to this host and the name `todo-rows` for 15 minutes. It is not an Appwrite login, proof of scope or runtime authorization.

The encrypted payload contains `todo-v1:`, the lowercase SHA-256 digest of the exact policy file, a newline and the key bytes. A consumer must reject unknown formats and changed policies before sending any request. Recheck validity independently: the digest alone proves neither freshness nor runtime identity.

A future separately reviewed, isolated server unit can use `LoadCredentialEncrypted=todo-rows:/run/appweval-todo-rows.cred`. **Do not add this to the dashboard unit.** No service is installed or started by this helper. The helper does not enable live operations or validate the contents of the key.

After a run or aborted setup, stop the authorized consumer, revoke the specific key in Appwrite and remove its confirmed envelope. Envelope expiry neither revokes the Appwrite key nor removes a credential already loaded by a running service. Do not replace unknown envelopes.
