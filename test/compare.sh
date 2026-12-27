#!/usr/bin/env bash
# Native offline control. Only the disposable repository gets new refs.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
root=$PWD
policy=$root/examples/task-board.score.json
base=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["baseline"])' "$policy")
objects=$(git rev-parse --path-format=absolute --git-path objects)
out=$(mktemp -d "$root/.dart_tool/comparison.XXXXXXXX")
echo "Private comparison: $out"
dart compile exe bin/compare.dart -o "$out/compare"
git init -q -b correct "$out/repo"
for package in examples/task_board examples/task_board/backend; do
  mkdir -p "$out/repo/$package/.dart_tool"
  cp "$package/.dart_tool/"package_{config,graph}.json "$out/repo/$package/.dart_tool/"
done
cd "$out/repo"
printf '%s\n' "$objects" > .git/objects/info/alternates
worker=examples/task_board/backend/lib/worker.dart
git read-tree "$base"
commit() {
  git -c user.name=fixture -c user.email=fixture@appweval.invalid commit-tree "$(git write-tree)" -p "$base" -m "$1"
}
correct=$(commit correct)
git update-ref refs/heads/correct "$correct"
# Drop the receipt write without changing the test, expectations or fixture.
mkdir -p "$(dirname "$worker")"
git show "$base:$worker" | grep -v 'db._receipts.putIfAbsent' > "$worker"
git add -- "$worker"
regressed=$(commit missing-receipt)
git update-ref refs/heads/regressed "$regressed"
# Changes to the grading suite must block before any candidate executes.
testfile=examples/task_board/test/board_test.dart
mkdir -p "$(dirname "$testfile")"
printf 'void main() {}\n' > "$testfile"
git add -- "$testfile"
tampered=$(commit changed-test)
run() {
  local status=0
  "$out/compare" "${4:-$policy}" "$correct" "$1" > "$out/$2.json" || status=$?
  [[ $status == "$3" ]] || { echo "Unexpected $2 exit: $status" >&2; exit 1; }
}
run "$tampered" tampered 2
# Reject a link in an otherwise editable slot, without resolving its target.
git read-tree "$base"
link=$(printf 'not-a-source' | git hash-object -w --stdin)
git update-index --cacheinfo "120000,$link,$worker"
run "$(commit symlink)" symlink 2
python3 - "$policy" "$out" <<'PY'
import json,sys,pathlib
policy=json.load(open(sys.argv[1]))
folder=pathlib.Path(sys.argv[2])
(folder/'sdk.json').write_text(json.dumps(dict(policy,frameworkRevision='0'*40)))
del policy['checks']['guest-completion']
policy['checks']['backend-contracts']['expected']=28
(folder/'wrong-count.json').write_text(json.dumps(policy))
PY
run "$regressed" wrong-sdk 2 "$out/sdk.json"
run "$regressed" baseline-blocked 2 "$out/wrong-count.json"
run "$regressed" comparison 1
python3 - "$out" <<'PY'
import json,sys,pathlib
folder=pathlib.Path(sys.argv[1])
for case,phase in [('tampered','candidate scope'),('symlink','candidate scope'),('wrong-sdk','toolchain')]:
    bad=json.loads((folder/(case+'.json')).read_text())
    assert bad['blocker']==phase and 'results' not in bad
blocked=json.loads((folder/'baseline-blocked.json').read_text())
assert blocked['blocker']=='baseline' and [r['role'] for r in blocked['results']]==['baseline']
report=json.loads((folder/'comparison.json').read_text())
assert report['staging']=='removed' and report['outcome']=='failed'
base,a,b=report['results']
assert [r['outcome'] for r in [base,a,b]]==['passed','passed','failed']
assert base['revision']!=a['revision']!=b['revision']
for name,check in b['checks'].items():
    assert base['checks'][name]['inputs']==a['checks'][name]['inputs']!=check['inputs']
    assert len(check['attempts'])==2 and not check['flaky']
    assert all(x['failed']>0 and x['cleanup']=='sandbox exited' for x in check['attempts'])
    print(name, [(x['passed'],x['failed']) for x in check['attempts']])
print('PASS: trusted baseline, two branches, repeated regression, changed-test refusal and cleanup')
PY
