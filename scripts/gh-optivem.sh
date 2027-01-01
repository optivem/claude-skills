#!/usr/bin/env bash
# The plugin's one door to gh-optivem (`gh optivem`): the minimum version it needs, the sync of one clone, the command
# that commits in one, and the tickets' statuses and links.
#
# Usage: gh-optivem.sh check
#          Prints `gh-optivem <version> (<minimum> or newer is needed)`, exit 0; exit 1 with the fix (the install or upgrade
#          command) on stderr when gh-optivem is missing, older than the minimum, or its version can't be read. A local dev
#          build has no version to compare: exit 0, and the line says it was not compared.
#        gh-optivem.sh sync [<clone>]
#          Pull, then push the clone (default: the current directory's): the `syncCommand` setting, or `gh optivem sync` when
#          it is null, run inside the clone. In a clone whose pushes and pulls are held (sync.sh --hold) always
#          `gh optivem sync`, which knows the hold and does neither; a custom command would push the held commits
#          (optivem/claude-skills#818). `gh optivem sync` prints one line, `<repo>: <what happened>`; a custom command's
#          output is printed as it is. Exit code: the command's own; gh optivem sync's are 0 ok (a skipped clone
#          included), 1 failed, 6 a conflict (aborted, nothing changed), 7 refused.
#        gh-optivem.sh sync-check [<clone>]
#          Whether `sync` can run there once no hold is set (the settings are readable, and gh-optivem is new enough when it
#          is the one to run), without running it: exit 0, or 1 with the reason on stderr.
#        gh-optivem.sh commit-cmd [--default] [--no-push] [--files-only] [<clone>]
#          Prints the command that commits in the clone, to run with `--paths "<files>"` (or `--all`: every tracked change)
#          and the message behind it: the `commitCommand` setting or, when it is null or with --default, `gh optivem commit`;
#          with `--yes` (it runs with no terminal), the flags given here and `--repo <the clone's absolute path>`
#          (optivem/claude-skills#242). `gh optivem commit --repo` only takes a clone that a *.code-workspace file names, so
#          the command also carries `--workspace=<dir>`: a file naming this clone alone, kept in its git dir, so a clone in
#          no workspace works too, from any directory. Exit 1 when gh-optivem is needed and `check` fails, on a
#          detached HEAD (also a stopped rebase; the commit would be lost at the next checkout), or for a linked
#          worktree, which `--repo` does not take.
#        gh-optivem.sh tickets [-C <clone>] [-R <owner/repo>] <command> <arguments>
#          `gh optivem tickets` (its `--help` documents each command, the output and the --json fields) for the clone's repo
#          (default: the current directory's; -R overrides it). In short: `list <status|intake> [--json]` (in work order; a `--json` line this account's
#          assignment alone kept from `workable`, with no live claim, is `workable` and `own_free`, claim-rule.sh),
#          `status <issue>` (empty line: none set), `move <issue> <status>`, `epics [<owner/repo>...] [--json]`; a status is
#          backlog, ready (= Todo), inProgress, inReview or done. `list` and `epics` leave out the tickets with a label of
#          the clone's `ignoreLabels` setting (optivem/claude-skills#846), and `list --json` those labelled
#          `pending-verification` (optivem/claude-skills#960). Links, also across repos: `link` or `unlink`
#          `<issue> --blocked-by <issue>` (or `--parent <issue>`; one that is there, or gone, already: nothing to do, exit 0)
#          and `links <issue>... [--json]` (blockers, parent, sub-issues; one issue costs 4 REST calls: for the blockers of
#          many issues `issue.sh blockers`). `check` runs first: an older gh-optivem answers a
#          command it does not know with its help and exit 0. What can't be read is never an empty list: exit 1 with the
#          reason, 5 when the repo isn't attached to this (cloud) session, 124 when the command, which makes many GitHub
#          calls, took longer than 5 times OPTIVEM_GH_TIMEOUT seconds (default 60, 0: no limit; optivem/claude-skills#861).
#
# Exit codes besides those: 1 not a git clone or the settings can't be read, 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The oldest gh-optivem that has every command and flag the plugin calls: raise it with the first call that needs more.
MIN_VERSION=1.19.0
. "$here/lib.sh"
. "$here/claim-rule.sh"

usage() { sed -n '5,43p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

check() {
  local out ver
  command -v gh >/dev/null 2>&1 || { echo "optivem: gh is not installed, so gh-optivem $MIN_VERSION can't run; fix: install the GitHub CLI, then gh extension install optivem/gh-optivem" >&2; return 1; }
  if ! out="$(gh optivem --version 2>&1 </dev/null)"; then
    echo "optivem: gh-optivem is missing or does not run ($(head -n1 <<<"$out" | tr -d '\r')); $MIN_VERSION or newer is needed; fix: gh extension install optivem/gh-optivem (already installed: gh extension upgrade optivem)" >&2
    return 1
  fi
  ver="$(head -n1 <<<"$out" | tr -d '\r' | sed -nE 's/^gh-optivem v?([^ ]+)$/\1/p')"
  case "$ver" in dev|dev-*) echo "gh-optivem $ver (a local dev build: its version was not compared with $MIN_VERSION)"; return 0 ;; esac
  if ! [[ "$ver" =~ ^([0-9]+\.[0-9]+\.[0-9]+)(-.+)?$ ]]; then
    echo "optivem: can't read gh-optivem's version from \`gh optivem --version\` ($(head -n1 <<<"$out" | tr -d '\r')); $MIN_VERSION or newer is needed; fix: gh extension upgrade optivem" >&2
    return 1
  fi
  # A pre-release of the minimum itself is older than it.
  if [ "$(printf '%s\n' "$MIN_VERSION" "${BASH_REMATCH[1]}" | sort -V | head -n1)" != "$MIN_VERSION" ] \
    || { [ "${BASH_REMATCH[1]}" = "$MIN_VERSION" ] && [ -n "${BASH_REMATCH[2]}" ]; }; then
    echo "optivem: gh-optivem $ver is installed, but $MIN_VERSION or newer is needed; fix: gh extension upgrade optivem" >&2
    return 1
  fi
  echo "gh-optivem $ver ($MIN_VERSION or newer is needed)"
}

# Sets top (the clone) and cmd (its sync command; empty: gh optivem sync, whose version is then checked). $2 = held: a
# hold on the clone counts.
resolve() {
  local gd
  top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '$1' is not in a git repo" >&2; return 1; }
  gd="$(cd "$top" && cd "$(git rev-parse --git-common-dir)" && pwd)" || { echo "optivem: can't find the git dir of $top" >&2; return 1; }
  cmd="$(bash "$here/config.sh" --get syncCommand "$top")" || { echo "optivem: can't read the plugin settings of $top" >&2; return 1; }
  [ "${2:-}" != held ] || [ ! -e "$gd/optivem-push-hold" ] || cmd=""
  [ -n "$cmd" ] || check >/dev/null
}

sync() {
  local out rc=0 line
  resolve "$1" held || return 1
  cd "$top" || return 1
  if [ -n "$cmd" ]; then bash -c "$cmd"; return; fi
  out="$(OPTIVEM_GH_TIMEOUT=0 gh_t optivem sync </dev/null)" || rc=$?
  out="$(tr -d '\r' <<<"$out")"
  line="$(sed -nE 's/^  (✓|⏭|⚠) //p' <<<"$out" | head -n1)"
  # No outcome line: show all it printed, never a made-up result.
  if [ -n "$line" ]; then echo "${top##*/}: $line"; else printf '%s\n' "$out"; fi
  return "$rc"
}

commit_cmd() {
  local default=false flags="" custom="" gd wd f want
  while [ $# -gt 0 ]; do
    case "$1" in
      --default) default=true; shift ;;
      --no-push|--files-only) flags+=" $1"; shift ;;
      -*) usage ;;
      *) break ;;
    esac
  done
  [ $# -le 1 ] || usage
  top="$(git -C "${1:-.}" rev-parse --show-toplevel 2>/dev/null)" || { echo "optivem: '${1:-.}' is not in a git repo" >&2; return 1; }
  $default || custom="$(bash "$here/config.sh" --get commitCommand "$top")" || { echo "optivem: can't read the plugin settings of $top" >&2; return 1; }
  if [ -n "$custom" ]; then printf '%s --yes%s --repo %q\n' "$custom" "$flags" "$top"; return; fi
  check >/dev/null || return 1
  if ! git -C "$top" symbolic-ref -q HEAD >/dev/null; then
    echo "optivem: $top is on a detached HEAD, so a commit there would be on no branch; fix: finish or abort a stopped rebase (git status names it), or check out a branch, then commit" >&2
    return 1
  fi
  if [ ! -d "$top/.git" ]; then
    echo "optivem: $top is a linked worktree or a submodule, which gh optivem commit --repo does not take; commit from inside it with: gh optivem commit --yes$flags --paths \"<files>\" \"<message>\"" >&2
    return 1
  fi
  gd="$(cd "$top/.git" && { pwd -W 2>/dev/null || pwd; })" || return 1
  wd="$gd/optivem-workspace"; f="$wd/clone.code-workspace"
  want="$(jq -nc --arg p "$top" '{folders: [{path: $p}]}' | tr -d '\r')" || return 1
  if [ "$(cat "$f" 2>/dev/null)" != "$want" ]; then
    mkdir -p "$wd" && printf '%s\n' "$want" > "$f.$$" && mv -f "$f.$$" "$f" || { echo "optivem: can't write $f" >&2; return 1; }
  fi
  printf 'gh optivem commit --yes%s --repo %q --workspace=%q\n' "$flags" "$top" "$wd"
}

# The open tickets of repo $1 with a label of the JSON array $2, as a JSON array of refs.
ignored_refs() {
  local l n refs=""
  while IFS= read -r l; do
    n="$(ghs api -X GET --paginate "repos/$1/issues" -f state=open -f labels="$l" -f per_page=100 --jq '.[].number')" || return
    refs+="$n"$'\n'
  done < <(jqr '.[]' <<<"$2")
  jq -Rnc --arg r "$1" '[inputs | rtrimstr("\r") | select(. != "") | "\($r)#\(.)"]' <<<"$refs"
}

# The claim rule over `list --json` lines on stdin (repo $1, clone $2): a ticket only this account's assignment kept from
# `workable` is workable. $3 true: the intake list, where a parent with open sub-issues is workable too.
own_workable() {
  local rows ref no stale='' th
  rows="$(mark_own_free "$1" "$2")" || return
  [ -n "$rows" ] || return 0
  th="$(ticket_headings "$2")" || return 1
  # The rows carry no body, and a `decision` label holds only while the body doesn't say it is no longer one.
  while IFS= read -r ref; do
    [ -n "$ref" ] || continue
    no="$(ghs api "repos/${ref%%#*}/issues/${ref#*#}" --jq "$nld_jq$headings_jq"".body | english_body($th) | no_longer_decision" </dev/null | tr -d '\r')" || { echo "optivem: could not read the body of $ref" >&2; return 1; }
    case "$no" in true) stale+="$ref " ;; false) ;; *) echo "optivem: could not read whether $ref is still a decision (got '$no')" >&2; return 1 ;; esac
  done < <(jqr 'select(.own_free == true and .outside != true) | select(any(.labels[]?; ascii_downcase | IN("decision", "discussion"))) | .ref' <<<"$rows")
  jq -c --argjson intake "$3" --arg stale "$stale" "$nld_jq"'.ref as $r | if .own_free == true and .outside != true
      and (held((.labels // []) | if ($r | IN($stale | split(" ")[])) then map(select(ascii_downcase | IN("decision", "discussion") | not)) else . end; "") | not)
      and ($intake or .parent != true) then .workable = true else . end' <<<"$rows" | tr -d '\r' \
    || { echo "optivem: gh optivem tickets list did not print JSON" >&2; return 1; }
}

tickets() {
  local dir=. slug="" limit verb a json=false need=false words=0 il='[]' o e rc=0 rows r refs all='[]' intake=false
  while [ $# -gt 0 ]; do
    case "$1" in
      -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
      -R) [ -n "${2:-}" ] || usage; slug="$2"; shift 2 ;;
      *) break ;;
    esac
  done
  verb="${1:-}"
  case "$verb" in list|status|move|epics|link|unlink|links) ;; *) usage ;; esac
  shift
  for a in "$@"; do
    case "$a" in --json) json=true ;; -*) ;; *) words=$((words + 1)); [ "${a,,}" != intake ] || intake=true ;; esac
    if [[ "$a" =~ ^#?[0-9]+$ ]]; then need=true; fi   # a bare number is an issue of the clone's repo
  done
  case "$verb:$words" in list:*|epics:0) need=true ;; esac
  check >/dev/null || return 1
  if $need && [ -z "$slug" ]; then
    slug="$(repo_of "$dir")" && [ -n "$slug" ] || die "could not resolve the GitHub repo of '$dir' (run it in a clone, or pass -R owner/repo)"
  fi
  case "$verb" in list|epics) il="$(ignore_labels "$dir")" || return 1 ;; esac
  set -- "$verb" "$@" ${slug:+--repo "$slug"}
  [ "$il" = '[]' ] || $json || set -- "$@" --json
  o="$(mktemp)"; e="$(mktemp)"; trap "rm -f '$errf' '$o' '$e'" EXIT
  gh_time_limit
  [[ "$OPTIVEM_GH_TIMEOUT" =~ ^[0-9]+$ ]] || die "OPTIVEM_GH_TIMEOUT '$OPTIVEM_GH_TIMEOUT' is not a whole number of seconds"
  limit=$((10#$OPTIVEM_GH_TIMEOUT * 5))
  OPTIVEM_GH_TIMEOUT="$limit" gh_t optivem tickets "$@" >"$o" 2>"$e" </dev/null || rc=$?
  if [ "$rc" -eq 124 ] || { [ "$rc" -eq 137 ] && [ "$limit" -ne 0 ]; }; then
    echo "optivem: gh timed out after ${limit}s (${slug:-no repo}): gh optivem tickets $*; retry, or raise OPTIVEM_GH_TIMEOUT" >&2
    return 124
  fi
  tr -d '\r' <"$e" >&2   # why it failed, or a warning (no epic order)
  if [ "$rc" -ne 0 ]; then
    [ "$rc" -ne 5 ] || return 5
    if grep -qE "$unattached|sessions are bound to their configured repositories" "$e"; then
      echo "optivem: the repository isn't attached to this session; attach it to the session (add_repo) and retry" >&2; return 5
    fi
    return 1
  fi
  # A ticket that waits for its reporter is in no list of work (optivem/claude-skills#960): dropped here, so it does not
  # depend on the installed gh-optivem. Only the JSON lines carry labels; its In review status keeps it out of the others.
  if [ "$verb" = list ] && { $json || [ "$il" != '[]' ]; } && grep -qi 'pending-verification' "$o"; then
    rows="$(jq -c 'select([(.labels // [])[] | ascii_downcase] | index("pending-verification") | not)' "$o" | tr -d '\r')" \
      || { echo "optivem: gh optivem tickets $verb did not print JSON" >&2; return 1; }
    printf '%s' "${rows:+$rows$'\n'}" > "$o"
  fi
  # gh optivem calls any assigned ticket not workable; one the claim rule frees is (optivem/claude-skills#1055).
  if [ "$verb" = list ] && $json; then own_workable "$slug" "$dir" "$intake" <"$o" >"$o.own" || return; mv -f "$o.own" "$o"; fi
  if [ "$il" = '[]' ]; then tr -d '\r' <"$o"; return; fi
  rows="$(jq -cs . <"$o")" || { echo "optivem: gh optivem tickets $verb did not print JSON" >&2; return 1; }
  if [ "$verb" = list ]; then
    jqr --argjson j "$json" --argjson il "$il" 'map(select(any(.labels[]; ascii_downcase | IN($il[])) | not))
      | to_entries[] | .value + {order: (.key + 1)} | if $j then tojson else "\(.ref) #\(.number) \(.title)" end' <<<"$rows"
    return
  fi
  for r in $(jqr 'map(.ref | sub("#.*"; "")) | unique[]' <<<"$rows"); do
    refs="$(ignored_refs "$r" "$il")" || die "could not read which tickets of $r have an ignored label"
    all="$(jq -nc --argjson a "$all" --argjson n "$refs" '$a + $n')"
  done
  jqr --argjson all "$all" --argjson j "$json" 'map(select(.ref | IN($all[]) | not))
    | ([.[] | select(.in_progress + .in_review > 0) | .ref] | .[0]) as $fly | map(. + {in_flight: (.ref == $fly)}) | sort_by(.in_flight | not) | .[]
    | if $j then tojson
      else "\(.ref) \(.priority) \(.title) | " + (if .total == 0 then "0 / 0, not split yet"
        else "\(.closed) / \(.total) done | \(.ready) ready | \(.in_progress) in progress | \(.blocked) blocked" end)
        + (if .in_flight then " | in flight" else "" end) end' <<<"$rows"
}

mode="${1:-}"; [ $# -eq 0 ] || shift
case "$mode" in
  check) [ $# -eq 0 ] || usage; check ;;
  sync) [ $# -le 1 ] || usage; sync "${1:-.}" ;;
  sync-check) [ $# -le 1 ] || usage; resolve "${1:-.}" ;;
  commit-cmd) commit_cmd "$@" ;;
  tickets) tickets "$@" ;;
  *) usage ;;
esac
