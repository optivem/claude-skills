# Shared helpers for the scripts in this folder; source it, don't run it:
#   . "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# Set blocked_msg before calling ghs to say what is skipped when the session blocks GraphQL.

# A failure that already exited 5 (session block) keeps its code and message; a timed-out gh call (124) keeps its code.
die() { local rc=$?; [ "$rc" -ne 5 ] || exit 5; echo "optivem: $*" >&2; [ "$rc" -ne 124 ] || exit 124; exit 1; }
# jq on Windows ends lines with CRLF; strip the CR so values compare cleanly.
jqr() { jq -r "$@" | tr -d '\r'; }

errf="$(mktemp)"; trap 'rm -f "$errf"' EXIT
blocked='GraphQL is not available|sessions are bound to their configured repositories'
unattached='access to this repository is not enabled for this session'
[ -n "${blocked_msg:-}" ] \
  || blocked_msg="this step can't run from this session (GitHub GraphQL is blocked, e.g. a cloud/phone session); skipping it"
# The owner/repo a gh api call names (repos/<owner>/<repo>/...), if any.
repo_in_args() {
  local a
  for a in "$@"; do
    if [[ "$a" =~ ^/?repos/([^/]+/[^/?]+) ]]; then echo "${BASH_REMATCH[1]}"; return; fi
  done
}
# A time limit for every gh call (optivem/claude-skills#861): OPTIVEM_GH_TIMEOUT seconds per call (0 or unset: none).
# A script opts in with gh_time_limit, which defaults it to 60 and exports it, so the scripts it runs inherit it.
gh_time_limit() { export OPTIVEM_GH_TIMEOUT="${OPTIVEM_GH_TIMEOUT:-60}"; }
# gh under that limit: a stalled call is killed and exits 124 (137 if it had to be killed hard).
gh_t() {
  local t="${OPTIVEM_GH_TIMEOUT:-0}"
  [[ "$t" =~ ^[0-9]+$ ]] || { echo "optivem: OPTIVEM_GH_TIMEOUT '$t' is not a whole number of seconds" >&2; return 2; }
  if [ "$t" -gt 0 ] && command -v timeout >/dev/null 2>&1; then timeout -k 5 "$t" gh "$@"; else gh "$@"; fi
}
# The text of the first `Touches:` line of an issue body read from stdin (a bold `**Touches**:` too); empty when none.
touches_line() {
  tr -d '\r' | grep -iE -m1 '^[[:space:]]*(\*\*)?Touches(\*\*)?[[:space:]]*:' \
    | sed -E 's/^[[:space:]]*(\*\*)?[Tt][Oo][Uu][Cc][Hh][Ee][Ss](\*\*)?[[:space:]]*:(\*\*)?//' || true
}
# The files of a `Touches:` text: words that look like a path, and a segment of one word; the build unit is not one.
touches_words() {
  awk '{
    sub(/[Bb]uild [Uu]nit.*$/, ""); gsub(/`/, "")
    n = split($0, seg, /[,;]/)
    for (s = 1; s <= n; s++) {
      m = split(seg[s], w, /[ \t]+/); one = 0
      for (i = 1; i <= m; i++) if (w[i] != "") one++
      for (i = 1; i <= m; i++) {
        t = w[i]; sub(/^\(/, "", t); sub(/[.):]+$/, "", t); sub(/\/$/, "", t)
        if (t == "" || t == "e.g" || t == "i.e") continue
        if (one == 1 || t ~ /[\/*]/ || t ~ /\.[A-Za-z0-9]+(::.*)?$/ || t ~ /::/) print t
      }
    }
  }' <<<"$1" | paste -sd ' ' -
}
# The gh call for a message: its words without --jq/-q filters and field values, cut to 200 characters.
gh_call() {
  local a s="gh" skip=""
  for a in "$@"; do
    if [ -n "$skip" ]; then skip=""; continue; fi
    case "$a" in --jq|-q|-f|-F|--raw-field|--field|-H|--header) skip=1; continue ;; esac
    s+=" $a"
  done
  printf '%s' "${s:0:200}"
}
# gh, but a session that blocks GraphQL, REST paths outside its repos, or a repo not attached to it exits 5
# with one line; a call over OPTIVEM_GH_TIMEOUT exits 124 with one line naming the repo and the call, never an empty result.
ghs() {
  local out rc=0 repo
  out="$(gh_t "$@" 2>"$errf")" || rc=$?
  if [ "$rc" -eq 124 ] || { [ "$rc" -eq 137 ] && [ "${OPTIVEM_GH_TIMEOUT:-0}" != 0 ]; }; then
    repo="$(repo_in_args "$@")"
    echo "optivem: gh timed out after ${OPTIVEM_GH_TIMEOUT}s (${repo:-no repo}): $(gh_call "$@"); retry, or raise OPTIVEM_GH_TIMEOUT" >&2
    exit 124
  fi
  if [ "$rc" -ne 0 ]; then
    if grep -q "$unattached" "$errf" || grep -q "$unattached" <<<"$out"; then
      repo="$(repo_in_args "$@")"
      echo "optivem: ${repo:-the repository} isn't attached to this session; attach it to the session (add_repo) and retry" >&2
      exit 5
    fi
    if grep -qE "$blocked" "$errf" || grep -qE "$blocked" <<<"$out" \
      || { [ "${1:-} ${2:-}" = "api graphql" ] && grep -q 'HTTP 403' "$errf"; }; then
      echo "optivem: $blocked_msg" >&2
      exit 5
    fi
    cat "$errf" >&2
    return "$rc"
  fi
  [ -z "$out" ] || tr -d '\r' <<<"$out"
}
# Native issue statuses (optivem/claude-skills#259): read from `.status.name` and written with `status`, both with this
# API version header. The flow is fixed: Backlog -> Todo -> In progress -> In review -> Done.
status_api=(-H "X-GitHub-Api-Version: 2026-03-10")
native_names="Backlog, Todo, In progress, In review, Done"
# A role key (backlog, ready, inProgress, inReview, done) or a native status name (any case) -> the native name; exit 1 else.
native_status() {
  case "$(tr '[:upper:]' '[:lower:]' <<<"$1" | tr -d '\r')" in
    backlog) echo Backlog ;;
    ready|todo) echo Todo ;;
    inprogress|"in progress"|in-progress) echo "In progress" ;;
    inreview|"in review"|in-review) echo "In review" ;;
    done) echo Done ;;
    *) return 1 ;;
  esac
}
# owner/repo of a clone (default: the current directory), from its origin remote (gh repo view only when that
# isn't a GitHub URL).
repo_of() {
  local dir="${1:-.}" slug
  slug="$(git -C "$dir" remote get-url origin 2>/dev/null | tr -d '\r' \
    | sed -nE 's#^(https://([^@/]+@)?github\.com/|git@github\.com:|ssh://git@github\.com(:22)?/)([^/]+/[^/]+)/?$#\4#p')" || slug=""
  slug="${slug%.git}"
  if [ -n "$slug" ]; then echo "$slug"; else (cd "$dir" && gh_t repo view --json nameWithOwner -q .nameWithOwner | tr -d '\r'); fi
}
# jq: `not_before` turns an issue body into the version of its first `Not before: [<owner/repo>] <version>` line (read
# as not-before.sh reads it, without a leading v; a date or date-time value whole, optivem/claude-skills#851), else null; `not_before_repo` into that line's <owner/repo> (the
# version is another repo's release, optivem/claude-skills#595), else null. Prepend "$nb_jq" to a jq program that uses it.
nb_jq='def not_before_line: [(. // "") | gsub("\r"; "") | split("\n")[]
  | capture("^[[:space:]]*(- )?([*][*])?[Nn]ot [Bb]efore:?([*][*])?:?[[:space:]]*`?((?<r>[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)[[:space:]]+`?)?v?(?<v>[0-9]{4}-[0-9]{2}-[0-9]{2}([ T][0-9]{2}:[0-9]{2}(:[0-9]{2})?)?([[:space:]]*((UTC|GMT)[+-][0-9]{1,2}(:?[0-9]{2})?|UTC|Z|[+-][0-9]{2}:?[0-9]{2}|[A-Z]{2,5}))?|[0-9]+([.][0-9]+){0,2}(-[0-9A-Za-z.-]+)?)")]
  | .[0];
  def not_before: not_before_line | if . == null then null else .v end;
  def not_before_repo: not_before_line | if . == null then null else .r end; '
# jq: `outside` is true for an author association that is not OWNER, MEMBER or COLLABORATOR (null counts as outside),
# an issue opened by an outside account: untrusted, never workable (optivem/claude-skills#290). Prepend "$outside_jq".
outside_jq='def outside: ((. // "") | ascii_upcase | IN("OWNER", "MEMBER", "COLLABORATOR") | not); '
# jq: `pipeline_bug` is true for an issue (REST object, or one whose .user is the login) filed by the pipeline-bug
# caller: author github-actions[bot] and the `<!-- pipeline-bug state=` marker in the body. Trusted (not outside) and
# refined (its body has the run, failing jobs and error tail), optivem/claude-skills#596. Prepend "$pipeline_bug_jq".
pipeline_bug_jq='def pipeline_bug: ((.user | if type == "object" then .login else . end) // "") == "github-actions[bot]"
  and ((.body // "") | test("<!--[[:space:]]*pipeline-bug[[:space:]]+state=")); '
# jq: `no_longer_decision` is true for an issue body whose `## Decisions` section has a line saying *No longer a
# decision*: a `decision`-labelled ticket with a stale label, worked as a normal ticket (optivem/claude-skills#366, #336).
# (The old `discussion` label and wording still count until a repo is migrated: priority.sh create renames the label, optivem/claude-skills#534.)
# `held($labels; $body)` is true when a label keeps the ticket from a worker: `deferred` (or the old `parked`), `stuck` (implement couldn't work it: refine takes it, optivem/claude-skills#624), `human`, `epic` (a roadmap-level capability, never worked itself: it follows its sub-issues, optivem/claude-skills#803), `run` (a skill run's ticket, optivem/claude-skills#597), `pending-verification` (fixed, waits for its reporter's answer, optivem/claude-skills#960), or `decision` (unless the
# body says it is no longer one). Prepend "$nld_jq".
nld_jq='def no_longer_decision: reduce ((. // "") | gsub("\r"; "") | split("\n")[]) as $l ({in: false, hit: false};
    if ($l | test("^#{1,2}[ \t]+Decisions([^A-Za-z0-9].*)?$"; "i")) then .in = true
    elif ($l | test("^#{1,2}[ \t]")) then .in = false
    elif .in and ($l | test("no longer a (decision|discussion)"; "i")) then .hit = true else . end) | .hit;
  def held($l; $b): any($l[]; ascii_downcase | IN("deferred", "parked", "stuck", "human", "run", "epic", "pending-verification")) or (any($l[]; ascii_downcase | IN("decision", "discussion")) and ($b | no_longer_decision | not)); '
# ignoreLabels (optivem/claude-skills#846): labels whose open issues every issue list leaves out. `ignore_labels [dir]` prints the
# effective setting of <dir>'s repo as a lowercase JSON array (a config read error is fatal, never "no ignore labels").
# `ignore_select <json array>` prints a jq filter (for `select(...)`-less use inside a pipeline) that drops an issue (a REST
# object with .labels[].name, or one with .labels as plain strings) carrying any of them; empty list: passes everything.
ignore_labels() {
  local v
  v="$(bash "$(dirname "${BASH_SOURCE[0]}")/config.sh" --get ignoreLabels "${1:-.}")" || { echo "optivem: could not read the ignoreLabels setting of ${1:-.} (config.sh failed)" >&2; return 1; }
  [ -n "$v" ] || v='[]'
  jq -e 'type == "array" and all(type == "string")' <<<"$v" >/dev/null 2>&1 \
    || { echo "optivem: the ignoreLabels setting of ${1:-.} is not an array of labels: $v" >&2; return 1; }
  jq -c 'map(ascii_downcase)' <<<"$v" | tr -d '\r'
}
ignore_select() { printf 'select(([.labels[] | (.name? // .) | ascii_downcase] | any(IN(%s[]))) | not)' "$1"; }
# headings (optivem/claude-skills#1071): the repo's own names for the ticket headings `Done when`, `Open questions`,
# `Decisions` and `Steps`, for tickets written in another language. `ticket_headings [dir]` prints the effective setting of
# <dir>'s repo as JSON (`{}` when unset; a config read error is fatal). Prepend "$headings_jq" to a jq program:
# `english_headings($h)` rewrites the body lines that start with one of those names (a `##` heading or a bold line) to
# the English name, so every reader below sees English; with no names the lines pass unchanged. `english_body($h)` does
# the same on a whole body (a string or null), e.g. before `no_longer_decision`.
ticket_headings() {
  local v
  v="$(bash "$(dirname "${BASH_SOURCE[0]}")/config.sh" --get headings "${1:-.}")" || { echo "optivem: could not read the headings setting of ${1:-.} (config.sh failed)" >&2; return 1; }
  [ -n "$v" ] || v='{}'
  jq -e 'type == "object" and all(.[]; type == "array" and all(.[]; type == "string"))' <<<"$v" >/dev/null 2>&1 \
    || { echo "optivem: the headings setting of ${1:-.} is not an object of heading lists: $v" >&2; return 1; }
  jq -c . <<<"$v" | tr -d '\r'
}
headings_jq='def english_headings($h):
  ([{key: "doneWhen", en: "Done when"}, {key: "openQuestions", en: "Open questions"}, {key: "decisions", en: "Decisions"},
   {key: "steps", en: "Steps"}
   | .en as $en | ($h[.key] // [])[] | select(test("[^[:space:]]"))
   | {en: $en, len: length, re: ("^(?<p>#{2,}[[:space:]]*|[*][*][[:space:]]*)" + gsub("(?<c>[\\\\^$.|?*+(){}\\[\\]])"; "\\\(.c)"))}]
  | sort_by(-.len)) as $names
  | if $names == [] then . else map(. as $x | (first($names[] | . as $n | select($x | test($n.re; "i"))
      | $x | sub($n.re; "\(.p)" + $n.en; "i")) // $x)) end;
  def english_body($h): (. // "") | gsub("\r"; "") | split("\n") | english_headings($h) | join("\n"); '
# ticket_commit <clone> <sha> <owner/repo>#<N> <own shas>: whose commit <sha> is, the one rule of stuck-branch.sh
# drop-commit and sync.sh --release (optivem/claude-skills#1002). Prints `own` (its subject names the ref and no other
# ticket, or it is the exact revert of one of <own shas>, space-separated full SHAs), `multi` (its subject names the ref
# and another ticket) or `none` (a mention in the body alone included). Returns 1 when the commit can't be read.
ticket_commit() {
  local dir="$1" sha="$2" ref="$3" own=" $4 " subject refs msg reverted tree undone rc=0
  subject="$(git -C "$dir" log -1 --format=%s "$sha")" || return 1
  refs="$(grep -oE '([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)?#[0-9]+' <<<"$subject")" || rc=$?
  [ "$rc" -le 1 ] || return 1  # 1: the subject names no ticket
  if grep -qxF -- "$ref" <<<"$refs"; then
    if grep -qvxF -- "$ref" <<<"$refs"; then echo multi; else echo own; fi
    return 0
  fi
  msg="$(git -C "$dir" log -1 --format=%B "$sha")" || return 1
  reverted="$(sed -n 's/^This reverts commit \([0-9a-f]\{40,\}\).*/\1/p' <<<"$msg")" || return 1
  reverted="${reverted%%$'\n'*}"
  if [ -n "$reverted" ] && [[ "$own" == *" $reverted "* ]]; then
    # Exact: undoing <reverted> on the parent gives this commit's tree (a conflict, exit 1, is not exact).
    rc=0; undone="$(git -C "$dir" merge-tree --write-tree --merge-base "$reverted" "$sha^" "$reverted^" 2>/dev/null)" || rc=$?
    [ "$rc" -le 1 ] || return 1
    tree="$(git -C "$dir" rev-parse --verify -q "$sha^{tree}")" || return 1
    if [ "$rc" -eq 0 ] && [ "$undone" = "$tree" ]; then echo own; return 0; fi
  fi
  echo none
}
# Reads done several at a time (optivem/claude-skills#1123): `par_read <dir> <function> <item>...` runs `<function>
# <item>` for each item, 8 at once, each in its own subshell with its own gh stderr file; `par_out <dir> <n>` prints
# what the nth (from 0) printed, and stops the caller with its message and exit code when it failed.
par_read() {
  local dir="$1" fn="$2" x n=0; shift 2
  for x in "$@"; do
    ( errf="$dir/$n.gh" rc=0; ( "$fn" "$x" ) >"$dir/$n.out" 2>"$dir/$n.err" || rc=$?; echo "$rc" >"$dir/$n.rc" ) &
    n=$((n + 1)); [ $((n % 8)) -ne 0 ] || wait
  done
  wait
}
par_out() {
  local rc; rc="$(cat "$1/$2.rc")" || exit 1
  cat "$1/$2.err" >&2
  [ "$rc" = 0 ] || exit "$rc"
  cat "$1/$2.out"
}
