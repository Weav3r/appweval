# Target checks before live integration

`doctor --check-policy NAME` adds a read-only configuration check to normal offline diagnostics. The Linux path is fixed at `/etc/appweval/targets.yaml`. The file and parent directories must be root-owned, not symlinks and not writable by group or others. Keep the file readable only by authorized operators. The CLI never creates it. No checkout, environment variable or alternate flag can select a different policy path. Keep credentials elsewhere.

Example for format review only. These are fictional identifiers, not a provisioned environment:

```yaml
version: 1
targets:
  demo:
    environment: dedicated-test
    endpoint: https://synthetic.invalid/v1
    project: example
    database: test-db
    tenant: tenant-a
    actor: actor-a
    runtimes: {client: app, database: db, function: fn, worker: job}
    operations: [read]
    expires: '2030-01-01T00:00:00.000Z'
```

Use one exact HTTPS endpoint and dedicated project per entry. Do not reuse the same endpoint/project pair under multiple names. Supported operation names are `read`, `fixture.create` and `fixture.delete`. They describe constraints for comparison, not executable commands. Expiry must be canonical UTC. The policy contains no project creation, deployment, schema, reset or key management capability.

## Task board only

Run `.dart_tool/appweval fixture preflight --todo --json`. This reads only the protected machine policy, not the console or Docker. It requires no School Report or RFG entries. It does not create an account, write a row, install a policy or unlock live commands. Even a pass reports `runtimeProof: not verified` and `liveAllowed: false`.

An operator can use the following **non-installable template** for the `appweval-todo` entry. Replace the angle-bracket fields with independently verified identifiers and a short UTC expiry. Never put keys or session data in this file. The `tenant` here is the owning Test Org, not a guest ID. The `actor` identifies the trusted fixture operator; guests need their own identity checks.

```yaml
version: 1
targets:
  appweval-todo:
    environment: dedicated-test
    endpoint: https://appw.appexpanse.space/v1
    project: appweval-todo
    database: todo
    tenant: '6b1d10420007fd2720f0'
    actor: '<fixture-operator-id>'
    runtimes:
      client: '<verified-client-id>'
      database: '<verified-database-runtime-id>'
      function: '4702df37a82c41cc17307037c3957f0bc406bd3820c1a5eb0ca812978b6848e3'
      worker: '<verified-worker-id>'
    operations: [read, fixture.create, fixture.delete]
    expires: '<UTC timestamp with milliseconds ending in Z>'
```

The Todo reader and relay take the endpoint only from this protected entry. Use `https://<lowercase-dns-name>/v1` on default port 443. IP literals, single labels, noncanonical names, other ports and URL credentials are refused. The project, database, tenant and function image remain pinned. Changing the endpoint does not move or verify a project. Update the [independent address pin and trust configuration](todo-credentials.md#fixed-destination-relay-not-installed) before any handoff. The separately pinned public-visibility smoke build is unchanged and must not be used to verify a different server.

The function value is the linux/amd64 Docker image ID without the `sha256:` prefix. The [Docker smoke check](appwlocal.md) checks that ID and the published loopback port independently of the policy. It does not establish the identity of the application code, external database, user or worker. Do not invent values for missing participants or use the test fixture IDs as policy.

## Pilot fixture preflight

Run `.dart_tool/appweval fixture preflight --json` to check both pilot entries in one read of the same protected file. The fixed aliases are `school-report` and `rfg`. Each must have an unexpired `dedicated-test` policy, a distinct project ID (even across different endpoint names), all four runtime IDs and `operations: [read, fixture.create, fixture.delete]`. The single read-only example above intentionally cannot pass this check. There is no repository or CLI override. The report omits target IDs and endpoints.

Exit 2 means blocked. Exit 0 means **configuration only**: neither the targets nor the operator's approval have been verified. `runtimeProof` stays `not verified` and `liveAllowed` stays false. No connection is made. Independently of preflight, the comparison code refuses fixture creation unless it can also verify and retire the fixture. A narrower `[read, fixture.delete]` policy can be compared for recovery but cannot start a new run. Ownership checks are still required.

`TargetPolicy.verify` compares independent observations with every declared identity field and the runtime for each role. It rejects missing, conflicting, future-dated and two-minute-old evidence, expired policies and unlisted operations. The synthetic tests exercise this comparison without credentials or I/O. The CLI accepts no externally supplied proof and always reports `liveAllowed: false`.

Before enabling any real operation, the operator must independently establish isolation, protect the evaluator and collect trustworthy runtime observations. A policy label or a response supplied by candidate code is not evidence. No real attestation adapter exists yet. Writes also need run ownership and cleanup safeguards. Do not invoke the Phoenix integration harness through appweval.
