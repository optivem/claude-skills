#!/usr/bin/env bash
# Tests for scripts/select-tickets.sh with `gh` stubbed on PATH (optivem/claude-skills#888): each selector form, local
# days (a ticket filed just after local midnight, both daylight-saving changes), an empty match, an unknown form, a
# failed gh call, the filters and plain refs, and the skills that document the forms. TZ is a POSIX rule (CET/CEST), so
# no zone database is needed. No network. Run: bash scripts/tests/select-tickets.test.sh
set -uo pipefail
src="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$2" = 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
eq() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '  want: %s\n  got:  %s\n' "$2" "$3"; fi; }

export STUB_DIR="$tmp" HOME="$tmp" USERPROFILE="$tmp" TZ='CET-1CEST,M3.5.0,M10.5.0/3'
export OPTIVEM_NOW=1797894000   # 2026-12-22 00:00 CET (2026-12-21 23:00 UTC)
mkdir -p "$tmp/bin"
git init -q "$tmp/r"; git -C "$tmp/r" remote add origin https://github.com/o/r.git
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
filter="" path=""
while [ $# -gt 0 ]; do
  case "$1" in --jq) filter="$2"; shift 2 ;; api|--paginate) shift ;; *) path="$1"; shift ;; esac
done
[ -z "${GH_FAIL:-}" ] || { echo "gh: HTTP 500" >&2; exit 1; }
case "$path" in
  repos/o/r/issues\?*) jq -cr "$filter" "$STUB_DIR/issues.json" ;;
  repos/o/s/issues\?*) jq -cr "$filter" <<<'[{"number":5,"title":"s","labels":[],"created_at":"2026-12-21T23:30:00Z"}]' ;;
  *) echo "gh stub: unexpected: $path" >&2; exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

issue() { printf '{"number":%s,"title":"%s","labels":[%s],"created_at":"%s"%s}' "$1" "${5:-t$1}" "${3:-}" "$2" "${4:-}"; }
# Local (CET/CEST) times beside each: 1 is 2026-12-21 00:30, 2 is 2026-12-20 23:30, 3 is 2026-12-22 00:30.
{ printf '['
  issue 1 2026-12-20T23:30:00Z; printf ,
  issue 2 2026-12-20T22:30:00Z; printf ,
  issue 3 2026-12-21T23:30:00Z; printf ,
  issue 4 2026-12-21T12:00:00Z '{"name":"P1"},{"name":"bug"}'; printf ,
  issue 514 2026-12-18T12:00:00Z; printf ,
  issue 528 2026-12-19T12:00:00Z; printf ,
  issue 529 2026-12-17T12:00:00Z; printf ,
  issue 20 2026-12-21T12:00:00Z '' ',"pull_request":{}'; printf ,
  issue 21 2026-12-21T12:00:00Z '{"name":"run"}'; printf ,
  issue 30 2026-03-28T23:30:00Z; printf ,   # 2026-03-29 00:30 CET: the 23-hour day
  issue 31 2026-03-29T21:30:00Z; printf ,   # 2026-03-29 23:30 CEST
  issue 32 2026-03-29T22:30:00Z; printf ,   # 2026-03-30 00:30 CEST
  issue 40 2026-10-24T22:30:00Z; printf ,   # 2026-10-25 00:30 CEST: the 25-hour day
  issue 41 2026-10-25T22:30:00Z; printf ,   # 2026-10-25 23:30 CET
  issue 42 2026-10-25T23:30:00Z             # 2026-10-26 00:30 CET
  printf ']'; } > "$tmp/issues.json"

# The read-only cases run side by side (a script start costs a second or two on Windows), then are checked in order.
# go <case> [env NAME=value] <args...> writes <case>.out, .err and .rc.
go() {
  local k="$1"; shift
  local e=(); [[ "${1:-}" != *=* ]] || { e=(env "$1"); shift; }
  ( ${e[@]+"${e[@]}"} bash "$src/scripts/select-tickets.sh" -C "$tmp/r" "$@" 2>"$tmp/$k.err" > "$tmp/$k.raw"
    echo $? > "$tmp/$k.rc"; tr -d '\r' < "$tmp/$k.raw" > "$tmp/$k.out" ) &
}
out() { cat "$tmp/$1.out"; }
rc() { cat "$tmp/$1.rc"; }
nums() { out "$1" | sed 's/.*#//' | tr '\n' ' ' | sed 's/ $//'; }

go today today
go yesterday yesterday
go date 2026-12-20
go range 2026-12-18..2026-12-21
go hashes '#514..#528'
go plainnums 514-528
go spring 2026-03-29
go autumn 2026-10-25
go empty 2026-01-01
bads=('last week' 2026-02-30 2026-12-21..2026-12-18 528-514 12)
for i in "${!bads[@]}"; do go "bad$i" "${bads[i]}"; done
wait
go ghfail GH_FAIL=1 today
go label --label BUG yesterday
go top --top 1 yesterday
go nolabel --label nope today
go refs '#9' '#3' other#2 https://github.com/o/x/issues/7 today
go kept '#9' 2026-01-01
wait

# Order: P1 first, then oldest.
eq "today starts at local midnight, full refs printed" "o/r#3" "$(out today)"
eq "yesterday, a ticket filed just after local midnight included" "4 1" "$(nums yesterday)"
eq "a date" "2" "$(nums date)"
eq "a date range, both ends included" "4 514 528 2 1" "$(nums range)"
eq "#A..#B" "514 528" "$(nums hashes)"
eq "A-B" "514 528" "$(nums plainnums)"
eq "23-hour day (spring forward)" "30 31" "$(nums spring)"
eq "25-hour day (fall back)" "40 41" "$(nums autumn)"
eq "empty match: exit 4" "4" "$(rc empty)"
eq "empty match: no refs" "" "$(out empty)"
eq "empty match: one line" "1" "$(grep -c 'no open ticket matches 2026-01-01' "$tmp/empty.err")"
for i in "${!bads[@]}"; do
  eq "'${bads[i]}' is refused: exit 2" "2" "$(rc "bad$i")"
  ok "'${bads[i]}': the accepted forms are named" "$(grep -q 'accepted forms: today, yesterday' "$tmp/bad$i.err"; echo $?)"
done
eq "a failed gh call is an error, not an empty match" "1" "$(rc ghfail)"
ok "and says so" "$(grep -q 'could not list the open issues of o/r' "$tmp/ghfail.err"; echo $?)"
eq "--label filters the matches" "4" "$(nums label)"
eq "--top cuts the matches" "4" "$(nums top)"
eq "--label and no match: exit 4" "4" "$(rc nolabel)"
eq "selectors combine with plain refs, each once" "$(printf 'o/r#9\no/r#3\no/other#2\no/x#7')" "$(out refs)"
eq "plain refs stay when a selector matches nothing" "o/r#9" "$(out kept)"

git init -q "$tmp/s"; git -C "$tmp/s" remote add origin https://github.com/o/s.git
go repo --repo o/s today; wait
eq "--repo picks the repos" "o/s#5" "$(out repo)"
rm -rf "$tmp/s"
printf '{"repos":["r","s"]}\n' > "$tmp/r/scope.json"
go own today; wait
eq "the repo's own scope.json gives the repos, an uncloned one too" "$(printf 'o/r#3\no/s#5')" "$(out own)"

for s in refine implement triage progress unblock; do
  f="$src/skills/issues/$s/SKILL.md"
  body="$(awk '/^## Input/{f=1;next} /^## /{f=0} f' "$f")"
  for form in select-tickets.sh '`today`' '`yesterday`' '`2026-12-21`' '`2026-12-18..2026-12-21`' '`#514..#528`' '`514-528`'; do
    ok "$s Input documents $form" "$(grep -qF -- "$form" <<<"$body"; echo $?)"
  done
done

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
