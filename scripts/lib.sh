# Shared helpers for the scripts in this folder; source it, don't run it:
#   . "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# Set blocked_msg before calling ghs to say what is skipped when the session blocks GraphQL.

# The gh wrapper. A script that calls gh directly and needs nothing else of this file sources only this part, which
# sets no trap and no variable: OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"
#
# A time limit for every gh call (optivem/claude-skills#861): OPTIVEM_GH_TIMEOUT seconds per call (0 or unset: none).
# A script opts in with gh_time_limit, which defaults it to 60 and exports it, so the scripts it runs inherit it.
gh_time_limit() { export OPTIVEM_GH_TIMEOUT="${OPTIVEM_GH_TIMEOUT:-60}"; }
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
# One gh call under <seconds> (0: no limit): a stalled call is killed and exits 124 (137 if it had to be killed hard).
gh_once() {
  local t="$1"; shift
  if [ "$t" -gt 0 ] && command -v timeout >/dev/null 2>&1; then timeout -k 5 "$t" gh "$@"; else gh "$@"; fi
}
# GitHub's rate limits (optivem/claude-skills#1106). Settings, all optional:
#   OPTIVEM_GH_WAIT=0     never wait (a hook a person waits on): a limited call fails at once
#   OPTIVEM_GH_TRIES      waits per call and limit before it counts as failed (default 3; five times that at a limit
#                         rate_limit does not list)
#   OPTIVEM_GH_LOW        gh_pace slows down below this remaining allowance (default 500)
#   OPTIVEM_GH_WAIT_LOG   where each refusal and wait is recorded, with the script for the hand-back (default ~/.claude/optivem-gh-waits.log)
#   OPTIVEM_GH_SLEEP, OPTIVEM_GH_NOW   replace `sleep` and the current epoch second (tests)
#   OPTIVEM_GH_WAITS      set by a script that limits a command's time (each-repo.sh, preflight.sh): a file gets one line
#                         of seconds per wait, which that limit does not count (gh_waited)
gh_now() { if [ -n "${OPTIVEM_GH_NOW:-}" ]; then echo "$OPTIVEM_GH_NOW"; else date +%s; fi; }
gh_sleep() {
  [ -z "${OPTIVEM_GH_WAITS:-}" ] || echo "$1" >>"$OPTIVEM_GH_WAITS"
  ${OPTIVEM_GH_SLEEP:-sleep} "$1"
}
# GH_WAITED: the seconds of waiting recorded in <file> (no file: 0). No $( ), so a poll spawns no process.
gh_waited() {
  local n; GH_WAITED=0
  [ -f "$1" ] || return 0
  while read -r n; do GH_WAITED=$((GH_WAITED + 10#$n)); done <"$1"
}
# short, hourly or nothing (not a rate limit: any other failure), from a failed call's stderr.
gh_limit_kind() { # bash's own matching, no process spawned: this runs on every failed call
  local m; m="$(<"$1")"
  shopt -s nocasematch   # callers read this through $( ), so it does not leak
  case "$m" in
    *"secondary rate limit"*|*"abuse detection"*|*"submitted too quickly"*) echo short ;;
    *"API rate limit exceeded"*|*"API rate limit already exceeded"*|*RATE_LIMITED*|*"primary rate limit"*) echo hourly ;;
    *"HTTP 429"*) echo short ;;
  esac
}
gh_wait_note() {
  local log="${OPTIVEM_GH_WAIT_LOG:-${HOME:-/tmp}/.claude/optivem-gh-waits.log}"
  echo "optivem: $1" >&2
  { mkdir -p "$(dirname "$log")" && printf '%s %s [%s]\n' "$(date +%Y-%m-%dT%H:%M:%S%z)" "$1" "${0##*/}" >>"$log"; } 2>/dev/null \
    || echo "optivem: could not record that wait in $log; name it in the hand-back yourself" >&2
}
# Seconds to wait at a limit: the hourly one until the reset GitHub gives (rate_limit costs no allowance), the
# short-term one as long as Retry-After says, else a minute; never over an hour. Prints `<seconds> <note>`: a note only
# when the reset time could not be read, and then 1200 s, so that the default three waits cover the whole hour.
# `unlisted` when rate_limit was read and lists no used-up resource: GitHub refuses with the hourly limit's message
# while most of the allowance is left, for some minutes (optivem/claude-skills#1141); gh_t asks again after a minute.
gh_limit_seconds() { # <kind> <time limit> <out file> <err file>
  local s="" reset why=""
  if [ "$1" = hourly ]; then
    if reset="$(set -o pipefail; gh_once "$2" api rate_limit --jq '[.resources[] | select(.remaining == 0) | .reset] | max // empty' 2>"$4.rate" </dev/null | tr -d '\r')"; then
      [ -n "$reset" ] || { rm -f "$4.rate"; echo unlisted; return 0; }
    else reset=""; fi
    if [[ "$reset" =~ ^[0-9]+$ ]]; then s=$((reset - $(gh_now) + 1)); [ "$s" -ge 1 ] || s=1
    else
      s=1200
      why="$(tr -d '\r' <"$4.rate" | grep . | tail -n1)" || why="no exhausted resource listed"
      why=" (the reset time could not be read from gh api rate_limit: ${why:0:150})"
    fi
    rm -f "$4.rate"
  else
    s="$(grep -ihE -m1 '^retry-after:' "$3" "$4" | tr -cd '0-9\n' | head -n1)" || s=""
    # gh prints no headers: ask once more with -i, which a still limited account answers with Retry-After.
    [ -n "$s" ] || s="$( { gh_once "$2" api -i user 2>&1 </dev/null || true; } | grep -i -m1 '^retry-after:' | tr -cd '0-9')" || s=""
  fi
  [ -n "$s" ] || s=60
  [ "$s" -le 3600 ] || s=3600
  echo "$s$why"
}
# What GitHub's headers say about a refusal rate_limit does not explain, for the log: one `api -i user`, never repeated.
# Prints the status line and the x-ratelimit-* and retry-after headers on one line.
gh_limit_headers() { # <time limit>
  { gh_once "$1" api -i user 2>/dev/null </dev/null || true; } | tr -d '\r' \
    | grep -iE '^(HTTP/|retry-after:|x-ratelimit-(resource|remaining|limit|reset):)' | paste -sd ';' - || true
}
# gh under the time limit, which waits at a rate limit and repeats the same call. Any other failure is returned as it
# is. The output of the last try alone is passed on, so a repeated --paginate call never prints a page twice.
gh_t() {
  local t="${OPTIVEM_GH_TIMEOUT:-0}" tries="${OPTIVEM_GH_TRIES:-3}" pace="${OPTIVEM_GH_PACE:-0}"
  local d a prev="" stdin="" rc kind secs why hourly=0 short=0 unlisted=0 n max head
  [[ "$t" =~ ^[0-9]+$ ]] || { echo "optivem: OPTIVEM_GH_TIMEOUT '$t' is not a whole number of seconds" >&2; return 2; }
  [[ "$tries" =~ ^[0-9]+$ ]] || { echo "optivem: OPTIVEM_GH_TRIES '$tries' is not a whole number" >&2; return 2; }
  for a in "$@"; do
    case "$a" in *=@-|--input=-|--body-file=-) stdin=1 ;; -) case "$prev" in --input|--body-file|-F) stdin=1 ;; esac ;; esac
    prev="$a"
  done
  # No mktemp: a process spawn per gh call is slow on Windows.
  d="${TMPDIR:-/tmp}/optivem-gh.${BASHPID:-$$}.$RANDOM$RANDOM"
  [ -z "$stdin" ] || cat >"$d.in"
  [ "$pace" = 0 ] || gh_sleep "$pace"
  while :; do
    rc=0
    if [ -n "$stdin" ]; then gh_once "$t" "$@" >"$d.out" 2>"$d.err" <"$d.in" || rc=$?
    else gh_once "$t" "$@" >"$d.out" 2>"$d.err" || rc=$?; fi
    [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ "$rc" -ne 137 ] || break
    kind="$(gh_limit_kind "$d.err")"
    # `gh optivem actions status --json` (a read) puts its failed reads in the JSON on stdout.
    if [ -z "$kind" ] && [ "${1:-} ${2:-}" = "optivem actions" ]; then
      jq -r '.repos[].errors[]' "$d.out" >"$d.lim" 2>/dev/null && kind="$(gh_limit_kind "$d.lim")"
      rm -f "$d.lim"
    fi
    [ -n "$kind" ] || break
    if [ "${OPTIVEM_GH_WAIT:-1}" = 0 ]; then
      gh_wait_note "GitHub rate limit ($kind): giving up after 0 waits: $(gh_call "$@")" 2>>"$d.err"
      break
    fi
    secs="" why=""
    if [ "$kind" = hourly ]; then
      read -r secs why <<<"$(gh_limit_seconds "$kind" "$t" "$d.out" "$d.err")"
      [ "$secs" != unlisted ] || kind=unlisted secs=""
    fi
    max=$tries
    case "$kind" in
      hourly) hourly=$((hourly + 1)); n=$hourly ;;
      short) short=$((short + 1)); n=$short ;;
      unlisted) unlisted=$((unlisted + 1)); n=$unlisted; max=$((tries * 5)) ;;
    esac
    if [ "$n" -gt "$max" ]; then
      gh_wait_note "GitHub rate limit ($kind): giving up after $((n - 1)) waits: $(gh_call "$@")" 2>>"$d.err"
      break
    fi
    if [ "$kind" = short ]; then read -r secs why <<<"$(gh_limit_seconds "$kind" "$t" "$d.out" "$d.err")"
    elif [ "$kind" = unlisted ]; then
      # 1, 2, 4 minutes, then every 5: a refusal seen here ended after 7 to 12 minutes. Never more often than a minute.
      secs=300; [ "$n" -gt 3 ] || secs=$((30 << n))
      why="(no used-up limit is listed by gh api rate_limit)"
      if [ "$n" = 1 ]; then
        head="$(gh_limit_headers "$t")"
        why="(no used-up limit is listed by gh api rate_limit; GitHub's headers: ${head:-not read})"
        # A Retry-After GitHub gives is honoured.
        if [[ "${head,,}" =~ retry-after:\ *([0-9]+) ]]; then secs=$((10#${BASH_REMATCH[1]})); [ "$secs" -ge 60 ] || secs=60; [ "$secs" -le 3600 ] || secs=3600; fi
      fi
    fi
    gh_wait_note "GitHub rate limit ($kind): waiting $secs s${why:+ $why}, then repeating: $(gh_call "$@")"
    gh_sleep "$secs"
  done
  [ ! -s "$d.out" ] || cat "$d.out"
  [ ! -s "$d.err" ] || cat "$d.err" >&2
  rm -f "$d.out" "$d.err" "$d.in"
  return "$rc"
}
# Before a larger batch of calls: when little of the hourly allowance is left (another computer on the account uses the
# same one), every later gh_t call, in child scripts too, first waits OPTIVEM_GH_PACE seconds, at most 10.
gh_pace() {
  local row pace
  [ "${OPTIVEM_GH_WAIT:-1}" != 0 ] || return 0   # a hook is never slowed down
  row="$(gh_once "${OPTIVEM_GH_TIMEOUT:-60}" api rate_limit --jq '[.resources.core, .resources.graphql] | min_by(.remaining) | "\(.remaining) \(.reset)"' 2>/dev/null </dev/null | tr -d '\r')" || row=""
  if ! [[ "$row" =~ ^([0-9]+)\ ([0-9]+)$ ]]; then
    echo "optivem: could not read the remaining GitHub allowance, so this batch is not slowed down" >&2
    return 0
  fi
  if [ "${BASH_REMATCH[1]}" -ge "${OPTIVEM_GH_LOW:-500}" ]; then unset OPTIVEM_GH_PACE; return 0; fi
  pace=$(( (BASH_REMATCH[2] - $(gh_now)) / (BASH_REMATCH[1] + 1) + 1 ))
  [ "$pace" -ge 1 ] || pace=1
  [ "$pace" -le 10 ] || pace=10
  [ -z "${OPTIVEM_GH_PACE:-}" ] || { export OPTIVEM_GH_PACE="$pace"; return 0; }
  export OPTIVEM_GH_PACE="$pace"
  gh_wait_note "GitHub allowance low (${BASH_REMATCH[1]} calls left): slowing down, $pace s before each call"
}
[ -z "${OPTIVEM_GH_LIB_ONLY:-}" ] || return 0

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
# The text of the first `Touches:` line of an issue body read from stdin (a bold `**Touches**:` too); empty when none.
touches_line() {
  tr -d '\r' | grep -iE -m1 '^[[:space:]]*(\*\*)?Touches(\*\*)?[[:space:]]*:' \
    | sed -E 's/^[[:space:]]*(\*\*)?[Tt][Oo][Uu][Cc][Hh][Ee][Ss](\*\*)?[[:space:]]*:(\*\*)?//' || true
}
# The files of a `Touches:` text: words that look like a path, and a segment of one word; the build unit is not one.
# touches_awk: `words(<line>, <prefix>)` prints each path-like word of one line after <prefix>, for a caller that
# reads many texts in one awk (similar.sh, optivem/claude-skills#1136).
touches_awk='function words(line, pre,   seg, w, n, s, m, i, one, t) {
    sub(/[Bb]uild [Uu]nit.*$/, "", line); gsub(/`/, "", line)
    n = split(line, seg, /[,;]/)
    for (s = 1; s <= n; s++) {
      m = split(seg[s], w, /[ \t]+/); one = 0
      for (i = 1; i <= m; i++) if (w[i] != "") one++
      for (i = 1; i <= m; i++) {
        t = w[i]; sub(/^\(/, "", t); sub(/[.):]+$/, "", t); sub(/\/$/, "", t)
        if (t == "" || t == "e.g" || t == "i.e") continue
        if (one == 1 || t ~ /[\/*]/ || t ~ /\.[A-Za-z0-9]+(::.*)?$/ || t ~ /::/) print pre t
      }
    }
  }'
touches_words() {
  awk "$touches_awk"' { words($0, "") }' <<<"$1" | paste -sd ' ' -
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
    # A call still limited after its waits is not a blocked session.
    [ -z "$(gh_limit_kind "$errf")" ] || { cat "$errf" >&2; return "$rc"; }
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
# jq, the design and mockup gates of prework.sh and close.sh (optivem/claude-skills#909, #1009, #1094): `unfenced` drops
# the fenced code blocks and trailing spaces from a body's lines; `gate($w)`, on those lines, is the status of the
# `## <w>` section from its first line: "approved" or "cleared" (`<w> status: approved (YYYY-MM-DD)`), "draft" (any other
# `<w> status` line), "unmarked" (a section without one), null (no section). Prepend "$gate_jq".
unfenced_jq='def unfenced: reduce .[] as $x ({f: false, o: []}; if ($x | test("^ {0,3}(```|~~~)")) then .f |= not elif .f then . else .o += [$x | sub("[[:space:]]+$"; "")] end)
    | .o; '
gate_jq="$unfenced_jq"'def gate($w): index("## " + $w) as $i
    | if $i == null then null
      else ([.[($i + 1):][] | select(. != "")] | .[0] // "")
        | if test("^" + $w + " status: approved \\([0-9]{4}-[0-9]{2}-[0-9]{2}\\)$") then "approved"
          elif test("^" + $w + " status: cleared \\([0-9]{4}-[0-9]{2}-[0-9]{2}\\)$") then "cleared"
          elif test($w + " status"; "i") then "draft" else "unmarked" end end; '
# Why a returned ticket with the comma-separated labels $1 never goes back to Ready, one reason per line; nothing when it
# may (optivem/claude-skills#838: deferred; #1095: implement skips a stuck one; #1103: it waits for a person). in-progress.sh
# and run-ticket.sh dead share it (#1131).
never_ready() {
  local l=",${1,,},"
  [[ "$l" != *,deferred,* ]] || echo "it is deferred"
  [[ "$l" != *,stuck,* ]] || echo "it is stuck"
  [[ "$l" != *,human,* && "$l" != *,decision,* ]] || echo "it waits for a person"
}
# jq: `outside` is true for an author association that is not OWNER, MEMBER or COLLABORATOR (null counts as outside),
# an issue opened by an outside account: untrusted, never workable (optivem/claude-skills#290). Prepend "$outside_jq".
outside_jq='def outside: ((. // "") | ascii_upcase | IN("OWNER", "MEMBER", "COLLABORATOR") | not); '
# jq: `pipeline_bug` is true for an issue (REST object, or one whose .user is the login) filed by the pipeline-bug
# caller: author github-actions[bot] and the `<!-- pipeline-bug state=` marker in the body. Trusted (not outside) and
# refined (its body has the run, failing jobs and error tail), optivem/claude-skills#596. Prepend "$pipeline_bug_jq".
pipeline_bug_jq='def pipeline_bug: ((.user | if type == "object" then .login else . end) // "") == "github-actions[bot]"
  and ((.body // "") | test("<!--[[:space:]]*pipeline-bug[[:space:]]+state=")); '
# jq: `left_out` is true for a REST issue whose body is never shown: an outside account's, a pipeline Bug excepted.
# Prepend "$outside_jq$pipeline_bug_jq$left_out_jq".
left_out_jq='def left_out: (.author_association | outside) and (pipeline_bug | not); '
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
# subject_refs <clone> <sha>: the tickets the commit's subject names, one per line (none: no output). A short `#N` is
# the clone's own repo's ticket (optivem/claude-skills#1169); one glued to a word (`lib#5`) stays as written, so it
# matches no owner/repo#N. Returns 1 when the commit, or the repo a short ref needs, can't be read.
subject_refs() {
  local subject refs ref repo="" rc=0
  subject="$(git -C "$1" log -1 --format=%s "$2")" || return 1
  refs="$(grep -oE '[A-Za-z0-9_./-]*#[0-9]+' <<<"$subject")" || rc=$?
  [ "$rc" -le 1 ] || return 1  # 1: the subject names no ticket
  for ref in $refs; do
    if [[ "$ref" == "#"* ]]; then
      [ -n "$repo" ] || repo="$(repo_of "$1")" && [ -n "$repo" ] \
        || { echo "optivem: can't resolve the GitHub repo of $1, so the short ref $ref in commit $2 can't be read" >&2; return 1; }
      ref="$repo$ref"
    fi
    echo "$ref"
  done
}
# body_defs (optivem/claude-skills#565, #1112): the sections of a ticket body, and `unanswered($l)`, the unticked
# `## Open questions` items no `## Decisions` line answers: the one rule of next-refine.sh and waiting-limit.sh for a
# question that waits on the user. A question the user put off ends in `(later <date>)` (`issue-body.sh --later`,
# optivem/claude-skills#1073): still unanswered, and `unanswered_items($l)` gives it with `later: true`. `lines` needs --argjson th (ticket_headings).
body_defs="$headings_jq$unfenced_jq"'
    def lines: (.body // "") | gsub("\r"; "") | split("\n") | english_headings($th);
    def heading(t): test("^(#{2,}[[:space:]]*" + t + "|[*][*][[:space:]]*" + t + "[[:space:]]*:?[[:space:]]*[*][*]:?)"; "i");
    def section($l; t): ([$l | to_entries[] | select(.value | heading(t)) | .key] | .[0]) as $i
      | if $i == null then []
        else ($l[($i + 1):]) as $rest
          | ([range(0; $rest | length) | select($rest[.] | test("^(#{1,6}[[:space:]]|[*][*][^*]+[*][*]:?[[:space:]]*$)"))] | .[0]) as $stop
          | (if $stop == null then $rest else $rest[:$stop] end) end;
    def bullet: "^[[:space:]]*[-*][[:space:]]+";
    def norm: ascii_downcase | gsub("[*`]"; "") | gsub("^[[:space:]]+|[[:space:]]+$"; "");
    def later_mark: "[[:space:]]*[(]later [0-9]{4}-[0-9]{2}-[0-9]{2}[)][[:space:]]*$";
    def unanswered_items($l): (section($l; "decisions") | map(select(test(bullet)) | sub(bullet; "") | norm | select(startswith("(draft)") | not))) as $dec
      | section($l | unfenced; "open questions")  # a box in a code block is an example (#1130)
      | map(select(test(bullet + "\\[ \\]"))
            | sub(bullet + "\\[ \\][[:space:]]*"; "")
            | {later: test(later_mark), t: (sub(later_mark; "") | sub("[[:space:]]+(—|–|-)[[:space:]]+Recommended.*$"; ""))}
            | .n = (.t | norm)
            | (.n | capture("^(?<k>[^?:]*)").k | gsub("[[:space:]]+$"; "")) as $k
            | select(($k | length) < 3 or ([$dec[] | startswith($k)] | any | not)));
    def unanswered($l): unanswered_items($l) | map(.n);'
# nfi_jq (optivem/claude-skills#1077): `not_for_implement` takes a ticket body and gives what its `Not for implement:
# <what it waits for>` line names (refine writes it: a ticket whose work implement must not code), or null. A line in a
# code fence doesn't count.
nfi_jq='def not_for_implement: [(. // "") | gsub("\r"; "") | split("\n")
    | reduce .[] as $x ({f: false, o: []}; if ($x | test("^ {0,3}(```|~~~)")) then .f |= not elif .f then . else .o += [$x] end)
    | .o[] | capture("^([*][*])?Not for implement:([*][*])?[[:space:]]*(?<t>.*[^[:space:]])"; "i") | .t] | .[0]; '
# ticket_commit <clone> <sha> <owner/repo>#<N> <own shas>: whose commit <sha> is, the one rule of stuck-branch.sh
# drop-commit and sync.sh --release (optivem/claude-skills#1002). Prints `own` (its subject names the ref and no other
# ticket, or it is the exact revert of one of <own shas>, space-separated full SHAs), `multi` (its subject names the ref
# and another ticket) or `none` (a mention in the body alone included). Returns 1 when the commit can't be read.
ticket_commit() {
  local dir="$1" sha="$2" ref="$3" own=" $4 " refs msg reverted tree undone rc=0
  refs="$(subject_refs "$dir" "$sha")" || return 1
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
  [ $# -le 1 ] || gh_pace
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
