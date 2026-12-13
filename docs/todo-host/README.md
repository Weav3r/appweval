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

### Test this machine before installation

Review `tools/check-todo-network` first. Run `tools/check-todo-network --system` as a normal user in a local terminal. Do not prefix the script with sudo. It uses sudo only for the system manager client. Each temporary unit runs the system Python interpreter as a non-root dynamic user with a private network. No Appwrite endpoint, key, policy or persistent service is required.

The reader must be able to create Unix sockets but not IPv4 or IPv6 sockets. The baseline must reach both loopback destinations. With the address filter, the sender must still reach the allowed destination before and after the refused packet. A blocked or incomplete check is not permission to proceed. `--user` compares the user manager without sudo; it cannot validate a system service. Neither mode verifies the installed relay or the actual server.

### Stage the inactive Arch package

Review `tools/arch/PKGBUILD`, the sysusers file and all helper sources. Run `tools/build-todo-host` as your normal user, with the restored Dart SDK and Arch build tools. It builds locally with `makepkg` and checks each packaged file against its input. It prints a private local path and SHA-256. There is no install script, signing step, service activation or policy in the package. Do not share the archive: Arch build metadata describes the build machine.

Before installation, inspect `pacman -Qlp "$pkg"` and rehearse `bash test/todo_package.sh "$pkg"` with `pkg` set to that path. Check for existing users, groups, units and files first. Do not adopt a pre-existing identity, bypass signature policy or use overwrite flags. After independent review, verify the exact archive hash and use the system package manager (`sudo pacman -U "$pkg"`) from a private local terminal. Never run the builder or checkout as root.

The host sysusers hook creates `appweval-reader` and the `appweval-policy` group. Account removal is not automatic on uninstall. The reader and dynamic relay identity can share read access to the non-secret policy via this group. Keep the policy directory root-owned and group-searchable, and the policy file root-owned and group-readable, not group-writable. No developer or dashboard identity should join the group. Recheck `/usr/local/libexec/appweval fixture preflight --todo --host --json` after installation. Until the operator supplies the four independent inputs (policy, address pin, exact allow rule and trust file), expect exit 2. Do not start the relay or issue credentials.

Operator-reviewed helper and relay files are described in [`todo-credentials.md`](../todo-credentials.md), including the destination helper, `seal-todo-key`, socket/service definitions and transport/relay code. Review those independently; this example set neither installs nor enables them. No live consumer or automatic installation is provided.
