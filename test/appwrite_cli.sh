#!/usr/bin/bash
# Offline capability smoke for the installed Appwrite CLI. No host HOME or
# session/config files are mounted; --unshare-all denies network access.
set -euo pipefail

# Use the installed npm distribution, not a version-specific Node directory.
command -v node >/dev/null && command -v appwrite >/dev/null || {
  echo 'This optional check requires Node and the installed Appwrite CLI.' >&2
  exit 2
}
node=$(realpath "$(command -v node)")
run_js=$(realpath "$(command -v appwrite)")
cli_root=$(dirname "$run_js")
[[ $run_js == */appwrite-cli/run.js ]] || { echo 'Expected the npm Appwrite CLI.' >&2; exit 2; }
package="$cli_root/node_modules/appwrite-cli-linux-x64"
rows="$PWD/test/appwrite_rows.py"

for path in "$node" "$run_js" "$package/bin/appwrite" "$rows"; do
  if [[ ! -f "$path" ]]; then
    printf 'missing required installed CLI input: %s\n' "$path" >&2
    exit 2
  fi
done

dart compile exe test/appwrite_fixture.dart -o .dart_tool/appwrite-fixture
/usr/bin/bwrap \
  --unshare-all --die-with-parent --new-session --clearenv \
  --setenv PATH /usr/bin --setenv HOME /home/smoke --setenv LC_ALL C \
  --dir /usr \
  --ro-bind /usr/bin /usr/bin --ro-bind /usr/lib /usr/lib \
  --symlink usr/lib /lib --symlink usr/lib /lib64 \
  --dev /dev --proc /proc --tmpfs /tmp --tmpfs /home --tmpfs /work \
  --dir /home/smoke --dir /opt --dir /opt/node_modules \
  --ro-bind "$node" /opt/node \
  --dir /opt/node_modules/appwrite-cli \
  --ro-bind "$run_js" /opt/node_modules/appwrite-cli/run.js \
  --dir /opt/node_modules/appwrite-cli/node_modules \
  --dir /opt/node_modules/appwrite-cli/node_modules/appwrite-cli-linux-x64 \
  --dir /opt/node_modules/appwrite-cli/node_modules/appwrite-cli-linux-x64/bin \
  --ro-bind "$package/package.json" /opt/node_modules/appwrite-cli/node_modules/appwrite-cli-linux-x64/package.json \
  --ro-bind "$package/bin/appwrite" /opt/node_modules/appwrite-cli/node_modules/appwrite-cli-linux-x64/bin/appwrite \
  --ro-bind "$rows" /rows.py \
  --ro-bind "$PWD/.dart_tool/appwrite-fixture" /fixtures \
  --chdir /work -- /usr/bin/bash -euo pipefail -c '
    appwrite() { /opt/node /opt/node_modules/appwrite-cli/run.js "$@"; }
    version=$(appwrite --version)
    [[ "$version" == "appwrite version 28.19.0" ]] || {
      printf "unexpected Appwrite CLI version: %s\\n" "$version" >&2; exit 1;
    }
    appwrite --help > /tmp/appwrite-help
    appwrite tablesdb --help > /tmp/tablesdb-help
    appwrite functions --help > /tmp/functions-help
    appwrite push --help > /tmp/push-help

    for command in create-row get-row list-rows delete-row; do
      grep -Eq "^[[:space:]]+$command[[:space:]]" /tmp/tablesdb-help || {
        printf "TablesDB command missing from help: %s\\n" "$command" >&2; exit 1;
      }
    done
    grep -Eq -- "--json([[:space:],]|$)" /tmp/appwrite-help || {
      echo "global --json option missing from help" >&2; exit 1;
    }
    grep -qw -- --raw /tmp/appwrite-help
    grep -qw create-deployment /tmp/functions-help
    grep -qw functions /tmp/push-help
    printf "%s\\n" "$version" "PASS: TablesDB commands, JSON options and deployment help (no push)"
    /usr/bin/python3 -I -B /rows.py /opt/node /opt/node_modules/appwrite-cli/run.js
  '
