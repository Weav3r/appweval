#!/usr/bin/bash
# Offline capability smoke for the installed Appwrite CLI. No host HOME or
# session/config files are mounted; --unshare-all denies network access.
set -euo pipefail

# Use the installed npm distribution, not a version-specific Node directory.
# Resolve native inputs directly; shell shims may invoke mise and read its
# global runtime selector, which is deliberately not available in the fake.
node=''
run_js=''
for candidate in "$HOME"/.local/share/mise/installs/node/*/bin/node; do
  [[ -x $candidate ]] || continue
  root=${candidate%/bin/node}/lib/node_modules/appwrite-cli
  if [[ -f $root/run.js && -f $root/node_modules/appwrite-cli-linux-x64/bin/appwrite ]]; then
    node=$(realpath "$candidate")
    run_js=$(realpath "$root/run.js")
    break
  fi
done
[[ -n $node && -n $run_js && $run_js == */appwrite-cli/run.js ]] || {
  echo 'This optional check requires native Node and the installed npm Appwrite CLI.' >&2
  exit 2
}
cli_root=$(dirname "$run_js")
package="$cli_root/node_modules/appwrite-cli-linux-x64"
rows="$PWD/test/appwrite_rows.py"

for path in "$node" "$run_js" "$package/bin/appwrite" "$rows"; do
  if [[ ! -f "$path" ]]; then
    printf 'missing required installed CLI input: %s\n' "$path" >&2
    exit 2
  fi
done

schema_mount=()
if [[ $# == 1 ]]; then
  dart bin/appweval.dart operator schema-plan --config examples/rfg.yaml --source "$1" > .dart_tool/schema-wire.json
  schema_mount=(--ro-bind "$PWD/.dart_tool/schema-wire.json" /schema-wire.json)
elif [[ $# != 0 ]]; then
  exit 2
fi
dart compile exe bin/appweval.dart -o .dart_tool/appweval-operator-test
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
  "${schema_mount[@]}" --ro-bind "$rows" /rows.py \
  --dir /etc/ssl/certs --dir /usr/local/bin \
  --ro-bind "$package/bin/appwrite" /usr/local/bin/appwrite \
  --ro-bind "$PWD/.dart_tool/appweval-operator-test" /appweval \
  --ro-bind "$PWD/.dart_tool/appwrite-fixture" /fixtures \
  --ro-bind "$PWD/test/actor_rehearsal.py" /actor_rehearsal.py \
  --ro-bind "$PWD/test/actor_worker.py" /actor_worker.py \
  --chdir /work -- /usr/bin/bash -euo pipefail -c '
    appwrite() { /opt/node /opt/node_modules/appwrite-cli/run.js "$@"; }
    version=$(appwrite --version)
    [[ "$version" == "appwrite version 28.19.0" ]] || {
      printf "unexpected Appwrite CLI version: %s\\n" "$version" >&2; exit 1;
    }
    appwrite --help > /tmp/appwrite-help
    appwrite databases --help > /tmp/databases-help
    for command in create-collection create-enum-attribute create-url-attribute create-string-attribute create-integer-attribute create-boolean-attribute create-datetime-attribute create-relationship-attribute create-index get-collection list-collections list-attributes list-indexes; do
      appwrite databases "$command" --help > "/tmp/$command-help"
    done
    require_flag() { grep -q -- "$2" "/tmp/$1-help" || { printf "Database CLI flag missing: %s %s\\n" "$1" "$2" >&2; exit 1; }; }
    for flag in --database-id --collection-id --name --document-security --enabled; do require_flag create-collection "$flag"; done
    for command in create-enum-attribute create-url-attribute create-string-attribute create-integer-attribute create-boolean-attribute create-datetime-attribute; do
      for flag in --database-id --collection-id --key --required --array --xdefault; do require_flag "$command" "$flag"; done
    done
    for flag in --elements; do require_flag create-enum-attribute "$flag"; done
    for flag in --size --encrypt; do require_flag create-string-attribute "$flag"; done
    for flag in --min --max; do require_flag create-integer-attribute "$flag"; done
    for flag in --database-id --collection-id --key --related-collection-id --type --two-way --two-way-key --on-delete; do require_flag create-relationship-attribute "$flag"; done
    for flag in --database-id --collection-id --key --type --attributes --orders; do require_flag create-index "$flag"; done
    require_flag get-collection --database-id
    require_flag list-collections --database-id
    require_flag list-attributes --database-id
    require_flag list-indexes --database-id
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
    printf "%s\\n" "$version" "PASS: Databases command/flag help, TablesDB commands, JSON options and deployment help (no push)"
    /usr/bin/python3 -I -B /rows.py /opt/node /opt/node_modules/appwrite-cli/run.js
  '
