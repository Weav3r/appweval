# Todo host configuration (review only)

Examples only; none are installed or activated by appweval. Do not use placeholders as configuration or infer identities. Independently verify every identity and endpoint address before an operator reviews any deployment. These files do not prove systemd/cgroup egress enforcement or authorize live access.

| Example | Intended path |
| --- | --- |
| `targets.yaml.example` | `/etc/appweval/targets.yaml` |
| `appweval-todo.hosts.example` | `/etc/appweval-todo.hosts` |
| `10-address.conf.example` | `/etc/systemd/system/appweval-todo-egress.service.d/10-address.conf` |

`targets.yaml.example` retains the required policy fields and canonical function image hash. Its angle-bracket values are invalid placeholders. The hosts mapping and systemd allow-list use the same independently verified numeric address; do not resolve or invent it here.

The `.dart_tool/appweval fixture preflight --todo --host --json` check is static configuration preflight only; it does not contact the consumer or establish runtime proof. The separately protected public CA file is `/etc/appweval/todo-ca.pem`.

The check expects a local nonlogin `appweval-reader` with a unique nonzero UID and nonzero primary GID. It checks the exact address rule above, a single IP matching the policy hostname, and a parseable public certificate bundle. It also checks protected paths and source hashes for `/etc/systemd/system/appweval-todo-egress.{socket,service}` and `/usr/local/libexec/{todo_relay.py,todo_transport.py,seal-todo-key}`. The compiled `/usr/local/libexec/{appweval,todo-destination}` binaries are checked for file type, protection and executable mode only. Have an operator verify the builds separately.

A blocked result lists check names without printing file contents. Run as the authorized reviewer, not as root from a checkout. A static pass cannot establish certificate authenticity, runtime identities, effective systemd overrides, cgroup enforcement, service access to files, key scopes or revocation. Keep the relay stopped and do not issue keys until the separate requirements are reviewed.

Operator-reviewed helper and relay files are described in [`todo-credentials.md`](../todo-credentials.md), including the destination helper, `seal-todo-key`, socket/service definitions and transport/relay code. Review those independently; this example set neither installs nor enables them. No live consumer or automatic installation is provided.
