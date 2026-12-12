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

## Pilot fixture preflight

Run `.dart_tool/appweval fixture preflight --json` to check both pilot entries in one read of the same protected file. The fixed aliases are `school-report` and `rfg`. Each must have an unexpired `dedicated-test` policy, a distinct project ID (even across different endpoint names), all four runtime IDs and `operations: [read, fixture.create, fixture.delete]`. The single read-only example above intentionally cannot pass this check. There is no repository or CLI override. The report omits target IDs and endpoints.

Exit 2 means blocked. Exit 0 means **configuration only**: neither the targets nor the operator's approval have been verified. `runtimeProof` stays `not verified` and `liveAllowed` stays false. No connection is made. Independently of preflight, the comparison code refuses fixture creation unless it can also verify and retire the fixture. A narrower `[read, fixture.delete]` policy can be compared for recovery but cannot start a new run. Ownership checks are still required.

`TargetPolicy.verify` compares independent observations with every declared identity field and the runtime for each role. It rejects missing, conflicting, future-dated and two-minute-old evidence, expired policies and unlisted operations. The synthetic tests exercise this comparison without credentials or I/O. The CLI accepts no externally supplied proof and always reports `liveAllowed: false`.

Before enabling any real operation, the operator must independently establish isolation, protect the evaluator and collect trustworthy runtime observations. A policy label or a response supplied by candidate code is not evidence. No real attestation adapter exists yet. Writes also need run ownership and cleanup safeguards. Do not invoke the Phoenix integration harness through appweval.
