#!/usr/bin/env bash
# Tests for scripts/dashboard.sh (optivem/claude-skills#583): the HTML from fixed status.sh output (--from-tsv), the
# escaping, the links, the error entries, the parked label, and the status.sh failure path (a stub). No network. Run: bash scripts/tests/dashboard.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
export HOME="$tmp/home"; mkdir -p "$HOME"
ok() { if [ "$1" = 0 ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL: $2"; fi; }
has() { grep -qF -- "$2" "$1"; ok $? "expected in $(basename "$1"): $2"; }
hasnt() { ! grep -qF -- "$2" "$1"; ok $? "unexpected in $(basename "$1"): $2"; }

printf '%s\n' \
 $'o/api\tsource\tboard' $'o/api\tstatus\t(intake)\t-\t2' $'o/api\tstatus\tBacklog\tbacklog\t10' $'o/api\tstatus\tReady\tready\t5' \
 $'o/api\tstatus\tIn Progress\tinProgress\t1' $'o/api\tstatus\tIn Review\tinReview\t3' $'o/api\tpipeline\tpass' \
 $'o/api\twaiting\tdecision\t#3\tDecide: <b>storage</b> & "more"' $'o/api\twaiting\tdeferred\t#5\tLater' \
 $'o/web\tsource\tlabels' $'o/web\tstatus\tReady\tready\t4' $'o/web\tstatus\tBacklog\tbacklog\terror (board.sh exit 4)' \
 $'o/web\tpipeline\tfail\tCI\tabc1234\t1\thttp://x\ttracked\t#9\trun' $'o/web\twaiting\thuman\t#6\tNeeds a person' \
 $'o/old\terror\tcould not list the open issues' $'o/none\tsource\tboard' $'o/none\tpipeline\tnone' \
 $'o/api\trun\to/api#50\t1/2\tok\timplement\t2h\tImplement run' > "$tmp/in.tsv"

out="$tmp/d.html"
bash "$scripts/dashboard.sh" --from-tsv "$tmp/in.tsv" --scope-text "4 repos from scope.json" --generated "2026-12-09 10:00" -o "$out" --json 2>"$tmp/err"
ok $? "exit 0 with repo errors"
has "$out" "<h1>1 of 4 repos have red pipelines; 9 tickets are ready; 2 could not be fully read</h1>"
has "$out" "4 repos from scope.json · generated 2026-12-09 10:00"
has "$out" '<div class="v">1/2</div><div class="l">Current run</div>'
has "$out" '<div class="tile ready"><div class="v">9</div>'
has "$out" '<div class="v">25</div><div class="l">Open tickets</div>'
has "$out" 'decision 1 · discussion/parked 1 · human 1'
has "$out" 'class="dot pass"'; has "$out" 'class="dot fail"'; has "$out" 'class="dot none"'
has "$out" 'href="https://github.com/o/web/actions"'
has "$out" 'style="flex:10;background:#60a5fa"'
has "$out" 'href="https://github.com/o/api/issues?q=is%3Aissue%20is%3Aopen%20label%3Adecision"'
has "$out" 'label%3A%22deferred%22'
has "$out" 'o/web/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22status%3A%20ready%22'   # label source: a status search
has "$out" 'https://github.com/o/api/issues/50'
# Escaping: a title is never raw HTML.
has "$out" '&lt;b&gt;storage&lt;/b&gt; &amp; &quot;more&quot;'; hasnt "$out" '<b>storage</b>'
# Errors are on the page and on stderr, never dropped.
has "$out" 'status Backlog: error (board.sh exit 4)'; has "$out" 'could not list the open issues'
has "$tmp/err" 'o/old: could not list the open issues'
has "$out" '>o/old<' ; has "$out" '>o/none<'
hasnt "$out" 'http://' ; hasnt "$out" '<script'; hasnt "$out" 'https://fonts'   # self-contained, no external requests
has "$out.json" '"repo":"o/old"'

# The parked label comes from --parked-label.
bash "$scripts/dashboard.sh" --from-tsv "$tmp/in.tsv" --scope-text s --generated g --parked-label parked -o "$tmp/p.html" 2>/dev/null
has "$tmp/p.html" 'label%3A%22parked%22'; has "$tmp/p.html" 'Discussion / parked (parked)'

# All green and no run: a calm title, no run.
printf 'o/a\tsource\tboard\no/a\tstatus\tReady\tready\t2\no/a\tpipeline\tpass\n' > "$tmp/g.tsv"
bash "$scripts/dashboard.sh" --from-tsv "$tmp/g.tsv" --scope-text s --generated g -o "$tmp/g.html" 2>/dev/null
has "$tmp/g.html" '<h1>All 1 repos have green pipelines; 2 tickets are ready</h1>'; has "$tmp/g.html" '<div class="v">none</div>'

# status.sh fails: the page still says so, with exit 0 and a message.
git -C "$tmp" init -q repo; git -C "$tmp/repo" remote add origin https://github.com/o/r.git
printf '#!/usr/bin/env bash\necho "boom" >&2; exit 1\n' > "$tmp/status-stub.sh"
OPTIVEM_STATUS_SH="$tmp/status-stub.sh" bash "$scripts/dashboard.sh" -C "$tmp/repo" -o "$tmp/f.html" 2>"$tmp/ferr" >/dev/null
ok $? "status.sh failure still writes the page"
has "$tmp/f.html" 'status.sh failed (exit 1): boom'; has "$tmp/ferr" 'status.sh failed'

# actionsStatusCommand set: status.sh prints `pipeline custom`; never green unchecked (optivem/claude-skills#615).
printf 'o/c\tsource\tboard\no/c\tpipeline\tcustom\tgh optivem actions status\n' > "$tmp/c.tsv"
bash "$scripts/dashboard.sh" --from-tsv "$tmp/c.tsv" --scope-text s --generated g -o "$tmp/c.html" 2>/dev/null
hasnt "$tmp/c.html" 'class="dot pass"'; has "$tmp/c.html" 'class="dot error"'
has "$tmp/c.html" 'pipeline: not checked (actionsStatusCommand: gh optivem actions status)'
# Live: the dashboard resolves `custom` with actions.sh (stubbed) for that repo.
printf '#!/usr/bin/env bash\nprintf "o/r\\tsource\\tboard\\no/r\\tpipeline\\tcustom\\tgh optivem actions status\\n"\n' > "$tmp/status-custom.sh"
printf '#!/usr/bin/env bash\n[ "$1 $2" = "--repo o/r" ] || { echo "bad args: $*" >&2; exit 2; }\nprintf "o/r\\tnone\\n"\n' > "$tmp/actions-stub.sh"
OPTIVEM_STATUS_SH="$tmp/status-custom.sh" OPTIVEM_ACTIONS_SH="$tmp/actions-stub.sh" \
  bash "$scripts/dashboard.sh" -C "$tmp/repo" -o "$tmp/l.html" 2>/dev/null >/dev/null
has "$tmp/l.html" 'class="dot none"'; hasnt "$tmp/l.html" 'class="dot pass"'
printf '#!/usr/bin/env bash\nprintf "o/r\\tfail\\tCI\\tabc1234\\t1\\thttps://github.com/o/r/actions/runs/1\\tuntracked\\n"\n' > "$tmp/actions-red.sh"
OPTIVEM_STATUS_SH="$tmp/status-custom.sh" OPTIVEM_ACTIONS_SH="$tmp/actions-red.sh" \
  bash "$scripts/dashboard.sh" -C "$tmp/repo" -o "$tmp/r.html" 2>/dev/null >/dev/null
has "$tmp/r.html" 'class="dot fail"'

# Bad arguments.
bash "$scripts/dashboard.sh" --bogus 2>/dev/null; [ $? -eq 2 ]; ok $? "bad argument exits 2"

echo "dashboard.test.sh: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
