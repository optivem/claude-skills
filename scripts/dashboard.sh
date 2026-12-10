#!/usr/bin/env bash
# A static HTML dashboard of every repo in scope (optivem/claude-skills#583): no Claude session, no tokens, no JS.
# Usage: dashboard.sh [-C <dir>] [--workspace] [--repo <x>]... [-o <file>] [--json] [--parked-label <name>]
#   scope        as /optivem:board (scope.sh): --repo (repeatable), --workspace, else the scope.json repos, else the current repo
#   -o <file>    where to write the page (default: dashboard.html in the current directory)
#   --json       also write the collected data next to the page (<file>.json), the renderer's input
#   --parked-label <name>  the label of parked tickets (default: the `parkedLabel` setting when set, else `deferred`);
#                the page's link for that column searches this label, so it works before and after optivem/claude-skills#371
# Test inputs: --from-tsv <file> reads status.sh output from a file instead of running it (with --scope-text <text>);
#   --generated <text> fixes the generated-at text.
# The page: the finding as the h1 (red pipelines, ready tickets), KPI tiles (red pipelines, ready, waiting on you, open
#   tickets, the open implement run ticked/total), per repo a pipeline light, a stacked bar of tickets per status
#   (intake, backlog, ready, in progress, review/acceptance/QA) and the waiting-on-you counts: decision and human, each
#   ticket once; deferred tickets are counted apart, never as waiting (optivem/claude-skills#669). Under a repo's bar its
#   Backlog sub-statuses: deferred, human and blocked (from status.sh's `blocked` lines, with the blocker refs, #697). Every count links to an
#   `is:open` issue search on GitHub (label searches where the label is known; a board status has no search, so it links
#   to the open issues). Values from issue titles, repo names and errors are HTML-escaped.
# The data comes from status.sh (which reuses actions.sh and board.sh), one read per repo, all repos in parallel. A repo that can't be read
#   (or a status whose count can't be read) shows its error on the page; it is never dropped silently. With the scope.json scope,
#   a listed repo with no clone in the workspace is an error too, so the page covers every repo of the file
#   (optivem/claude-skills#638). A fresh machine or a hosted build sets up its workspace with dashboard-setup.sh first.
# Exit codes: 0 the page was written with every repo read, 1 the page could not be written, or the scope could not be
#   resolved, 2 bad arguments, 3 the page was written but has read errors (a repo, a status count, a pipeline or the runs;
#   they are on the page and one line each on stderr): a build that publishes the page fails on 3.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
status_sh="${OPTIVEM_STATUS_SH:-$here/status.sh}"   # a stub in scripts/tests/dashboard.test.sh
actions_sh="${OPTIVEM_ACTIONS_SH:-$here/actions.sh}" # the same
usage() { sed -n '3,6p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

dir=. out=dashboard.html ws=false json=false repos=() parked="" tsv="" scope_text="" generated=""
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    -o) [ -n "${2:-}" ] || usage; out="$2"; shift 2 ;;
    --workspace) ws=true; shift ;;
    --repo) [ -n "${2:-}" ] || usage; repos+=(--repo "$2"); shift 2 ;;
    --json) json=true; shift ;;
    --parked-label) [ -n "${2:-}" ] || usage; parked="$2"; shift 2 ;;
    --from-tsv) [ -n "${2:-}" ] || usage; tsv="$2"; shift 2 ;;
    --scope-text) [ -n "${2:-}" ] || usage; scope_text="$2"; shift 2 ;;
    --generated) [ -n "${2:-}" ] || usage; generated="$2"; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$generated" ] || generated="$(date '+%Y-%m-%d %H:%M')"
if [ -z "$parked" ]; then parked="$(bash "$here/config.sh" --get parkedLabel "$dir" 2>/dev/null | tr -d '\r')"; fi
[ -n "$parked" ] || parked=deferred

if [ -n "$tsv" ]; then
  raw="$(cat "$tsv")" || { echo "optivem: dashboard: cannot read $tsv" >&2; exit 1; }
else
  flags=()
  # scope.sh's notes (e.g. a scope.json repo with no clone) go to stderr: keep them out of the listing it prints.
  sc="$(bash "$here/scope.sh" -C "$dir" $($ws && echo --workspace) "${repos[@]}" 2>"${TMPDIR:-/tmp}/dashboard-scope.$$")"; rc=$?
  scerr="$(tr -d '\r' <"${TMPDIR:-/tmp}/dashboard-scope.$$")"; rm -f "${TMPDIR:-/tmp}/dashboard-scope.$$"
  if [ "$rc" -ne 0 ]; then echo "optivem: dashboard: could not resolve the scope: $scerr" >&2; exit 1; fi
  sc="$(tr -d '\r' <<<"$sc")"
  read -r _ kind count file <<<"$(head -n1 <<<"$sc")"
  case "$kind" in
    scope.json) flags=(--scope); scope_text="$count repos from scope.json" ;;
    workspace) flags=(--workspace); scope_text="$count repos of the workspace" ;;
    repo) while read -r r _; do flags+=(--repo "$r"); done < <(tail -n +2 <<<"$sc"); scope_text="$count repos by --repo" ;;
    *) flags=(); scope_text="the current repo" ;;
  esac
  raw="$(bash "$status_sh" -C "$dir" "${flags[@]}" 2>"${TMPDIR:-/tmp}/dashboard-err.$$")"; rc=$?
  err="$(tr -d '\r' <"${TMPDIR:-/tmp}/dashboard-err.$$" | head -n3)"; rm -f "${TMPDIR:-/tmp}/dashboard-err.$$"
  if [ "$rc" -ne 0 ] || [ -z "$raw" ]; then
    echo "optivem: dashboard: status.sh failed (exit $rc): $err" >&2
    raw="$(printf '(scope)\terror\tstatus.sh failed (exit %s): %s' "$rc" "$err")"
  fi
  # scope.json lists a repo that is not cloned: an error entry, never a silently shorter page.
  if [ "$kind" = scope.json ]; then
    gone=0
    while IFS= read -r m; do
      [ -n "$m" ] || continue
      raw+=$'\n'"$(printf '%s\terror\tlisted in scope.json but not cloned in the workspace' "$m")"; gone=$((gone+1))
    done < <(bash "$here/workspace.sh" --scope --missing "$dir" 2>/dev/null | tr -d '\r')
    scope_text="$((count+gone)) repos from scope.json"
  fi
  # A repo with `actionsStatusCommand` set gets `pipeline custom <command>` from status.sh, which the page can't read:
  # ask actions.sh for its fixed fields instead (optivem/claude-skills#615). On failure the `custom` line stays and the
  # collector shows it as an error, never as green.
  resolved=""
  while IFS= read -r line; do
    IFS=$'\t' read -r r k v _ <<<"$line"
    if [ "$k" = pipeline ] && [ "$v" = custom ]; then
      a="$(cd "$dir" && bash "$actions_sh" --repo "$r" 2>/dev/null | tr -d '\r')"
      if [ $? -eq 0 ] && [ -n "$a" ] && ! grep -qv "^$r"$'\t' <<<"$a"; then
        line="$(sed "s#^$r"$'\t'"#$r"$'\tpipeline\t'"#" <<<"$a")"
      else
        echo "optivem: dashboard: $r: actions.sh could not read the pipelines" >&2
      fi
    fi
    resolved+="$line"$'\n'
  done <<<"$raw"
  raw="$resolved"
fi

# Collector: status.sh's tab-separated facts -> one JSON document.
collect='
def n: (try tonumber catch null);
(split("\n") | map(select(length > 0) | rtrimstr("\r") | split("\t"))) as $l
| ($l | map(select(.[1] | IN("run", "run-item", "last-run") | not) | .[0])
   | reduce .[] as $r ([]; if index([$r]) then . else . + [$r] end)) as $names
| def bucket($roles): if ($roles | test("inReview")) then "review"
    elif ($roles | test("ready")) then "ready" elif ($roles | test("inProgress")) then "progress"
    elif ($roles | test("backlog")) then "backlog" else "other" end;
  {
  scope: $scope, generated: $gen, parked: $parked,
  repos: [ $names[] as $r | ($l | map(select(.[0] == $r))) as $x
    | ([$x[] | select(.[1] == "status")]) as $st
    | ([$x[] | select(.[1] == "priority" and (.[2] | IN("P0","P1","P2","P3")))]) as $pr
    | ([$x[] | select(.[1] == "pipeline") | .[2]]) as $pl
    | { repo: $r,
        source: ([$x[] | select(.[1] == "source") | .[2]] | first // ""),
        errors: ([$x[] | select(.[1] == "error") | .[2]]
                 + [$st[] | select((.[4] | n) == null) | "status \(.[2]): \(.[4])"]
                 + [$x[] | select(.[1] == "pipeline" and .[2] == "error") | "pipeline: \(.[3:] | join(" "))"]
                 + [$x[] | select(.[1] == "pipeline" and .[2] == "custom") | "pipeline: not checked (actionsStatusCommand: \(.[3:] | join(" ")))"]
                 + [$x[] | select(.[1] == "pipeline" and (.[2] | IN("pass", "none", "fail", "error", "waiting", "custom") | not)) | "pipeline: unknown state \(.[2])"]),
        buckets: ( [$st[] | select((.[4] | n) != null) | {k: (if .[2] == "(intake)" then "intake" else bucket(.[3]) end), name: .[2], roles: .[3], n: (.[4] | n)}]
                   + (if ($st | length) == 0 and ($pr | length) > 0 then [{k: "backlog", name: "open (priority only)", roles: "backlog", n: ([$pr[] | .[3] | n] | add)}] else [] end)
                   | group_by(.k) | map({key: .[0].k, value: {n: (map(.n) | add), name: .[0].name, roles: .[0].roles}}) | from_entries ),
        pipeline: (if any($pl[]; . == "fail") then "fail"
                   elif any($pl[]; IN("pass", "none", "waiting") | not) or ($pl | length) == 0 then "error"
                   elif all($pl[]; . == "none") then "none" else "pass" end),
        waiting: ([$x[] | select(.[1] == "waiting" and .[2] != "deferred") | {k: .[2], ref: .[3], title: (.[4] // "")}]
                  | reduce .[] as $w ([]; if any(.[]; .ref == $w.ref) then . else . + [$w] end)),
        deferred: ([$x[] | select(.[1] == "deferred") | {ref: .[2], title: (.[3] // "")}]
                   + [$x[] | select(.[1] == "waiting" and .[2] == "deferred") | {ref: .[3], title: (.[4] // "")}]
                   | reduce .[] as $w ([]; if any(.[]; .ref == $w.ref) then . else . + [$w] end)),
        blocked: ([$x[] | select(.[1] == "blocked") | {ref: .[2], title: (.[3] // ""), by: (.[4] // "")}]),
        failing: ([$x[] | select(.[1] == "pipeline" and .[2] == "fail") | .[3]])
      } ],
  runs: ([$l[] | select(.[1] == "run" and .[2] != "error") | {ref: .[2], progress: .[3], state: .[4], kind: .[5], title: (.[7] // "")}]),
  runErrors: ([$l[] | select(.[1] == "run" and .[2] == "error") | .[3]]),
  lastRun: ([$l[] | select(.[1] == "last-run") | {ref: .[2], state: .[3], progress: .[4], title: (.[5] // "")}] | first)
}'
data="$(jq -c -R -s --arg scope "$scope_text" --arg gen "$generated" --arg parked "$parked" "$collect" <<<"$raw")" \
  || { echo "optivem: dashboard: could not parse the status output" >&2; exit 1; }

# Renderer: the JSON -> one self-contained HTML page.
render='
def e: tostring | @html;
def q: @uri;
def gh($r; $query): "https://github.com/\($r)/issues?q=\(($query) | q)";
def cell($r; $n; $query; $cls): if $n == 0 then "<span class=\"zero\">0</span>"
  else "<a class=\"\($cls)\" href=\"\(gh($r; $query) | e)\">\($n)</a>" end;
def keys5: ["intake", "backlog", "ready", "progress", "review"];
def lbl: {intake: "Intake", backlog: "Backlog", ready: "Ready", progress: "In Progress", review: "Review · Acceptance · QA"};
def colour: {intake: "#94a3b8", backlog: "#60a5fa", ready: "#2563eb", progress: "#1e293b", review: "#7c3aed"};
def count($r; $k): (.buckets[$k].n // 0);
def squery($r; $k): if $r.source == "native" and $r.buckets[$k] and $r.buckets[$k].name != "(intake)" then
    "is:issue is:open status:\"\($r.buckets[$k].name)\"" else "is:issue is:open" end;
def wq($k; $parked): {decision: "is:issue is:open label:decision", deferred: "is:issue is:open label:\"\($parked)\"", human: "is:issue is:open label:human"}[$k];
def wn($r; $k): [$r.waiting[] | select(.k == $k)] | length;
. as $d
| ($d.repos | length) as $total
| ($d.repos | map(select(.pipeline == "fail")) | length) as $red
| ($d.repos | map(select((.errors | length) > 0)) | length) as $bad
| ([$d.repos[] | count(.repo; "ready")] | add // 0) as $ready
| ([$d.repos[] | . as $r | keys5[] | . as $k | $r | count($r; $k)] | add // 0) as $open
| ($d.repos | map(wn(.; "decision")) | add // 0) as $wd
| ($d.repos | map(.deferred | length) | add // 0) as $wp
| ($d.repos | map(wn(.; "human")) | add // 0) as $wh
| ($wd + $wh) as $wait
| ([$d.runs[] | select(.kind == "implement")] ) as $impl
| (if ($impl | length) > 0 then $impl[0] elif ($d.runs | length) > 0 then $d.runs[0]
   elif $d.lastRun != null and $d.lastRun.state == "open" then $d.lastRun else null end) as $run
| (if $total == 0 then "No repos to show"
   elif $red > 0 then "\($red) of \($total) repos have red pipelines; \($ready) tickets are ready"
   else "All \($total) repos have green pipelines; \($ready) tickets are ready" end
   + (if $bad > 0 then "; \($bad) could not be fully read" else "" end)) as $title
| def tile($label; $value; $sub; $cls): "<div class=\"tile \($cls)\"><div class=\"v\">\($value)</div><div class=\"l\">\($label | e)</div><div class=\"s\">\($sub)</div></div>";
  def runlink($ref): ($ref | capture("^(?<r>[^#]+)#(?<n>[0-9]+)$") // null) as $m
    | if $m then "<a href=\"https://github.com/\($m.r | e)/issues/\($m.n)\">\($ref | e)</a>" else ($ref | e) end;
"<!doctype html>
<html lang=\"en\"><head><meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<meta name=\"color-scheme\" content=\"light dark\">
<title>\($title | e)</title>
<style>
:root{color-scheme:light dark;--bg:#fff;--fg:#14171f;--mut:#667085;--line:#e4e7ec;--card:#f8f9fb;--red:#d92d20;--green:#12b76a}
@media(prefers-color-scheme:dark){:root{--bg:#0f1218;--fg:#e8eaf0;--mut:#98a2b3;--line:#262b36;--card:#171b24}}
body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.45 Manrope,system-ui,-apple-system,\"Segoe UI\",Roboto,sans-serif}
main{max-width:1040px;margin:0 auto;padding:32px 20px 48px}
h1{font-size:28px;line-height:1.2;margin:0 0 6px;letter-spacing:-.01em}h2{font-size:15px;margin:32px 0 10px;color:var(--mut);text-transform:uppercase;letter-spacing:.06em}
.sub{color:var(--mut);margin:0 0 24px}a{color:inherit;text-decoration-color:var(--mut)}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(160px,1fr));gap:12px}
.tile{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:14px 16px}
.tile .v{font-size:30px;font-weight:700}.tile .l{font-weight:600}.tile .s{color:var(--mut);font-size:13px}
.tile.ready .v{display:inline-block;background:#ffd84a;color:#14171f;padding:0 10px;border-radius:6px}
.tile.red .v{color:var(--red)}
.row{display:grid;grid-template-columns:minmax(150px,230px) 1fr 64px;gap:12px;align-items:center;padding:8px 0;border-top:1px solid var(--line)}
.dot{display:inline-block;width:12px;height:12px;border-radius:50%;margin-right:8px;vertical-align:-1px;box-sizing:border-box}
.dot.pass{background:var(--green)}.dot.fail{background:var(--red)}.dot.none{border:2px solid var(--mut)}.dot.error{background:#f79009}
.bar{display:flex;height:22px;border-radius:5px;overflow:hidden;background:var(--line)}.bar a,.bar span{color:#fff;font-size:12px;text-align:center;line-height:22px;min-width:0;overflow:hidden;text-decoration:none}
.tot{text-align:right;font-variant-numeric:tabular-nums}.zero{color:var(--mut)}
.legend{display:flex;flex-wrap:wrap;gap:14px;color:var(--mut);font-size:13px;margin:6px 0}.legend i{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:5px}
.err{color:var(--red);font-size:13px;grid-column:1/-1}.subs{color:var(--mut);font-size:13px;grid-column:1/-1}
table{border-collapse:collapse;width:100%}th,td{padding:8px 10px;border-top:1px solid var(--line);text-align:right}th:first-child,td:first-child{text-align:left}th{color:var(--mut);font-weight:600;font-size:13px}
tfoot td{font-weight:700}.items{margin:14px 0;padding-left:20px;color:var(--mut)}.items b{color:var(--fg)}footer{margin-top:36px;color:var(--mut);font-size:13px}
</style></head><body><main>
<h1>\($title | e)</h1>
<p class=\"sub\">\($d.scope | e) · generated \($d.generated | e)</p>
<div class=\"tiles\">"
+ tile("Pipelines red"; "<a href=\"#repos\">\($red)</a>"; "of \($total) repos"; (if $red > 0 then "red" else "" end))
+ tile("Ready"; $ready; "tickets ready to implement"; "ready")
+ tile("Waiting on you"; $wait; "decision \($wd) · human \($wh) · deferred \($wp) apart"; "")
+ tile("Open tickets"; $open; "intake, backlog, ready, in progress, review"; "")
+ tile("Current run"; (if $run then "\($run.progress | e)" else "none" end);
       (if $run then "\(runlink($run.ref))" + (if ($d.runs | length) > 1 then " +\(($d.runs | length) - 1) more" else "" end) else "no open implement run" end); "")
+ "</div>"
+ (if ($d.runErrors | length) > 0 then "<p class=\"err\">Runs could not be read: \($d.runErrors | join("; ") | e)</p>" else "" end)
+ "<h2 id=\"repos\">Tickets per repo</h2>
<div class=\"legend\">" + ([keys5[] | "<span><i style=\"background:\(colour[.])\"></i>\(lbl[.] | e)</span>"] | join("")) + "</div>"
+ ([$d.repos[] | . as $r
    | ([keys5[] | . as $k | ($r.buckets[$k].n // 0)] | add // 0) as $t
    | "<div class=\"row\"><div><a class=\"dot \($r.pipeline)\" title=\"pipelines: \(if $r.pipeline == "pass" then "green" elif $r.pipeline == "fail" then "red" elif $r.pipeline == "none" then "no workflows" else "unknown" end)\" href=\"https://github.com/\($r.repo | e)/actions\"></a>\($r.repo | e)</div>"
      + "<div class=\"bar\">" + ([keys5[] | . as $k | ($r.buckets[$k].n // 0) as $n | select($n > 0)
          | "<a style=\"flex:\($n);background:\(colour[$k])\" title=\"\(lbl[$k] | e): \($n)\" href=\"\(gh($r.repo; squery($r; $k)) | e)\">\($n)</a>"] | join("")) + "</div>"
      + "<div class=\"tot\">" + cell($r.repo; $t; "is:issue is:open"; "") + "</div>"
      + (($r.deferred | length) as $p | wn($r; "human") as $h | ($r.blocked | length) as $b
         | if $p + $h + $b == 0 then "" else "<div class=\"subs\">Backlog: deferred \($p) · human \($h) · blocked \($b)"
           + ([$r.blocked[] | "; <a href=\"https://github.com/\($r.repo | e)/issues/\(.ref | ltrimstr("#") | e)\">\(.ref | e)</a> blocked by \(.by | e)"] | join("")) + "</div>" end)
      + ([$r.errors[] | "<div class=\"err\">\(. | e)</div>"] | join("")) + "</div>"] | join(""))
+ "<h2>Waiting on you</h2><table><thead><tr><th>Repo</th><th>Decision</th><th>Human</th><th>Total</th><th>Deferred (\($d.parked | e), not counted)</th></tr></thead><tbody>"
+ ([$d.repos[] | . as $r | wn($r; "decision") as $a | ($r.deferred | length) as $b | wn($r; "human") as $c
    | "<tr><td>\($r.repo | e)</td><td>\(cell($r.repo; $a; wq("decision"; $d.parked); ""))</td><td>\(cell($r.repo; $c; wq("human"; $d.parked); ""))</td><td>\($a + $c)</td><td>\(cell($r.repo; $b; wq("deferred"; $d.parked); ""))</td></tr>"] | join(""))
+ "</tbody><tfoot><tr><td>Total</td><td>\($wd)</td><td>\($wh)</td><td>\($wait)</td><td>\($wp)</td></tr></tfoot></table>"
+ (if $wait > 0 then "<ul class=\"items\">" + ([$d.repos[] | . as $r | $r.waiting[] | select(.k | IN("decision", "human"))
    | "<li><b>\(.k | e)</b> <a href=\"https://github.com/\($r.repo | e)/issues/\(.ref | ltrimstr("#") | e)\">\($r.repo | e)\(.ref | e)</a> \(.title | e)</li>"] | join("")) + "</ul>" else "" end)
+ "<footer>Made by <code>scripts/dashboard.sh</code> of the optivem plugin from <code>status.sh</code> (the same reads as <code>/optivem:board</code>): one static file, no scripts, no external requests, no Claude session. Every count links to the matching open-issue search on GitHub; a board status has no issue search, so it links to the repo&rsquo;s open issues. Re-run the script to refresh it.</footer>
</main></body></html>"'
mkdir -p "$(dirname "$out")" 2>/dev/null
if ! jq -r "$render" <<<"$data" | tr -d '\r' >"$out" || [ ! -s "$out" ]; then
  echo "optivem: dashboard: could not write $out" >&2; exit 1
fi
if $json; then printf '%s\n' "$data" >"$out.json" || { echo "optivem: dashboard: could not write $out.json" >&2; exit 1; }; fi
jq -r '(.repos[] | select(.errors | length > 0) | "optivem: dashboard: \(.repo): \(.errors | join("; "))"), (.runErrors[] | "optivem: dashboard: runs: \(.)")' <<<"$data" >&2
echo "wrote $out"
sed -n 's/^<h1>\(.*\)<\/h1>$/\1/p' "$out"
bad="$(jq '[.repos[] | select(.errors | length > 0)] + .runErrors | length' <<<"$data" | tr -d '\r')"
[ "${bad:-1}" -eq 0 ] || { echo "optivem: dashboard: $bad read errors (above); the page shows them" >&2; exit 3; }
exit 0
