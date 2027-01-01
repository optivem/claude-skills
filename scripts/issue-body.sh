#!/usr/bin/env bash
# Edit an issue body with less risk when two sessions may write at once (optivem/claude-skills#319): re-read the body,
# apply the one-line change, PATCH, wait briefly (OPTIVEM_BODY_SETTLE seconds, default 2), re-read and check the change
# is still there; if a racing write overwrote it, re-apply it (up to 5 attempts, with a growing backoff). GitHub has no compare-and-swap on bodies, so
# two writes in the very instant between one's read and its PATCH can still race; a lost line is detected and
# re-written, not prevented. refine, implement and create use it wherever they write a `## Decisions` line or
# tick an `## Open questions` checkbox, never a hand-made read-modify-write PATCH. The body is normalised to LF line endings.
#
# Usage: issue-body.sh <owner/repo#N> [--draft "<question text>"] [--decision "<line>"]... [--tick "<question text>"]...
#                      [--append-section <file>]
#   --draft "<text>"     first remove every draft decision line (`- (draft) ...`) that contains <text>: a debate's
#                        current leaning is written as `--draft <q> --decision "- (draft) <q>: <leaning>"` and replaced
#                        the same way by the next leaning or the final answer (optivem/claude-skills#529)
#   --decision "<line>"  append the line (a `- ...` bullet) at the end of the `## Decisions` section (added at the end of
#                        the body when there is none). A heading named in the repo's `headings.decisions` setting counts too
#                        (repeatable: every line is written, in the order given; optivem/claude-skills#1075)
#   --tick "<text>"      tick the one open `- [ ]` item whose line contains <text> (repeatable)
#   --append-section <file>  add the section in <file> (its first line a `## <Heading>`, e.g. `## Diagnosis`) at the end
#                        of the body, or replace the section with that heading when the body has one. The body is read
#                        raw from the API (also an issue opened by a bot or an outside account, whose text `issue.sh body`
#                        leaves out), so the rest of the body is always kept: the write fails when a line of the body read
#                        before it is missing after it (optivem/claude-skills#594). The section is never printed.
# Another session may have decided it first: a decision line already in the body, or a --tick item already ticked, prints
# `already decided elsewhere: <the line>` and the write is skipped (exit 0, nothing of the other session is overwritten).
# Prints `recorded: <ref>` after a verified write. Fails (exit 1) when --tick matches no item or several, or when the
# change is not in the body after the retry.
# A decision line or section for a public repo that names a private repo of the account is refused, nothing written
# (public-text.sh, optivem/claude-skills#973).
# Exit codes: 0 ok (written, or already decided elsewhere), 1 error, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"
. "$here/public-text.sh"
gh_time_limit
usage() { echo 'Usage: issue-body.sh <owner/repo#N> [--draft "<question text>"] [--decision "<line>"]... [--tick "<question text>"]... [--append-section <file>]' >&2; exit 2; }
die() { echo "optivem: $*" >&2; exit 1; }

ref="" decisions=() draft="" section="" ticks=()
while [ $# -gt 0 ]; do
  case "$1" in
    --decision) [ -n "${2:-}" ] || usage; decision="$(printf '%s' "$2" | tr -d '\r')"
      printf '%s\n' ${decisions[@]+"${decisions[@]}"} | grep -qxF -- "$decision" || decisions+=("$decision")   # the same line twice is written once
      shift 2 ;;
    --tick) [ -n "${2:-}" ] || usage; ticks+=("$2"); shift 2 ;;
    --draft) [ -n "${2:-}" ] || usage; draft="$2"; shift 2 ;;
    --append-section) [ -n "${2:-}" ] || usage; section="$2"; shift 2 ;;
    -h|--help|-*) usage ;;
    *) if [ -z "$ref" ]; then ref="$1"; else usage; fi; shift ;;
  esac
done
[ -n "$ref" ] || usage
[ "${#decisions[@]}" -gt 0 ] || [ -n "$draft" ] || [ -n "$section" ] || [ "${#ticks[@]}" -gt 0 ] || usage
case "$ref" in
  */*#[0-9]*) repo="${ref%#*}"; num="${ref##*#}" ;;
  *) die "'$ref' is not <owner/repo>#<N>" ;;
esac
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" "$errf"' EXIT
heading=""
if [ -n "$section" ]; then
  [ -s "$section" ] || die "the section file '$section' is missing or empty"
  tr -d '\r' < "$section" | awk 'NF || started { started = 1; print }' > "$tmp/section"
  heading="$(head -n1 "$tmp/section" | sed 's/[[:space:]]*$//')"
  [[ "$heading" =~ ^##[[:space:]]+[^[:space:]] ]] || die "the section file '$section' must start with a '## <Heading>' line (got: ${heading:0:60})"
fi

# A transferred issue: the old ref redirects, so reads return the new issue and a write to the old ref does not stick (optivem/claude-skills#576).
check_moved() {
  local url want; url="$(gh_t api "repos/$repo/issues/$num" --jq .html_url 2>/dev/null | tr -d "\r")" || return 0
  want="/$repo/issues/$num"
  case "${url,,}" in *"${want,,}") return 0 ;; esac
  case "$url" in https://*/issues/*) ;; *) return 0 ;; esac
  local rest="${url#*github.com/}"
  die "$ref was transferred: it now lives at ${rest%/issues/*}#${rest##*/} ($url); use that ref"
}
check_moved
# Only the text this call adds is checked: the rest of the body is there already (optivem/claude-skills#973).
added=()
for decision in ${decisions[@]+"${decisions[@]}"}; do added+=("decision line" "$decision"); done
[ -z "$section" ] || added+=("section" "$(cat "$tmp/section")")
[ "${#added[@]}" -eq 0 ] || check_public_text "$repo" . "${added[@]}" || exit 1

# The repo's own names for `## Decisions` (the `headings` setting, optivem/claude-skills#1071), one per line: from the
# current directory's clone when it is the ticket's repo, else that repo's clone (workspace.sh, from any folder). With no
# clone found only the user settings count, said as a `note:` line (answers.sh passes those on), never silently.
decision_names=""
if [ "${#decisions[@]}" -gt 0 ]; then
  cl="" why=""
  if git rev-parse --git-dir >/dev/null 2>&1; then
    if here_repo="$(repo_of . 2>"$tmp/repo-err")"; then
      if [ "${here_repo,,}" = "${repo,,}" ]; then cl=.; fi
    else why="the repo of $PWD could not be read: $(tail -n1 "$tmp/repo-err"); "; fi
  fi
  if [ -z "$cl" ]; then
    # workspace.sh stops at the first folder it cannot name: the repos it listed before that still count.
    if list="$(bash "$here/workspace.sh" . 2>"$tmp/ws-err")"; then why+="the workspace has no clone of it"
    else why+="workspace.sh failed: $(tail -n1 "$tmp/ws-err")"; fi
    cl="$(awk -v r="${repo,,}" 'tolower($1) == r { sub(/^[^ ]+ /, ""); print; exit }' <<<"$list")"
  fi
  [ -n "$cl" ] || echo "note: no clone of $repo found ($why), so its own settings were not read: headings.decisions is from the user settings only; check $ref for a second Decisions heading" >&2
  th="$(ticket_headings "${cl:-$tmp}")" || die "could not read the headings setting"
  decision_names="$(jqr '.decisions // [] | .[] | select(test("[^[:space:]]"))' <<<"$th")"
fi

read_body() { gh_t api "repos/$repo/issues/$num" --jq '.body // ""' | tr -d '\r' > "$tmp/body" || die "could not read $ref; check gh auth and the ref"; }

drafts_out() { awk -v t="$draft" '!($0 ~ /^[[:space:]]*- \(draft\) / && index($0, t))'; }
drafts_in() { awk -v t="$draft" 't != "" && $0 ~ /^[[:space:]]*- \(draft\) / && index($0, t) { n++ } END { print n + 0 }' "$tmp/body"; }

# Build $tmp/new from $tmp/body; $skipped names what another session already did.
apply() {
  skipped="" theirs=""
  if [ -n "$draft" ]; then drafts_out < "$tmp/body" > "$tmp/new"; else cp "$tmp/body" "$tmp/new"; fi
  local t m
  for t in ${ticks[@]+"${ticks[@]}"}; do
    m="$(awk -v t="$t" 'index($0, t) && $0 ~ /^[[:space:]]*- \[ \]/' "$tmp/new" | wc -l | tr -d ' ')"
    if [ "$m" -eq 0 ]; then
      local done_line
      done_line="$(grep -E '^[[:space:]]*- \[[xX]\]' "$tmp/new" | grep -F -m1 -- "$t" || true)"
      [ -n "$done_line" ] || die "tick match count 0 for '$t' in $ref: no open question contains it; check the text"
      skipped="$done_line"
      theirs="$(grep -vE '^[[:space:]]*- \[[ xX]\]' "$tmp/new" | grep -E '^[[:space:]]*- ' | grep -F -m1 -- "$t" || true)"
      continue
    fi
    [ "$m" -eq 1 ] || die "tick match count $m for '$t' in $ref: use more of the question's text"
    awk -v t="$t" '!d && index($0, t) && $0 ~ /^[[:space:]]*- \[ \]/ { sub(/- \[ \]/, "- [x]"); d = 1 } { print }' "$tmp/new" > "$tmp/new2"
    mv "$tmp/new2" "$tmp/new"
  done
  if [ -n "$section" ]; then
    # Replace the section with the same heading (up to the next `## ` heading), else append it after a blank line.
    awk -v h="$heading" -v f="$tmp/section" '
      function emit(  l) { while ((getline l < f) > 0) print l; close(f) }
      { a[NR] = $0 }
      END {
        s = 0
        for (i = 1; i <= NR; i++) { t = a[i]; sub(/[[:space:]]+$/, "", t); if (t == h) { s = i; break } }
        if (!s) {
          last = NR; while (last > 0 && a[last] ~ /^[[:space:]]*$/) last--
          for (i = 1; i <= last; i++) print a[i]
          if (last) print ""
          emit(); exit
        }
        e = NR + 1
        for (i = s + 1; i <= NR; i++) if (a[i] ~ /^## /) { e = i; break }
        for (i = 1; i < s; i++) print a[i]
        emit()
        if (e <= NR) print ""
        for (i = e; i <= NR; i++) print a[i]
      }' "$tmp/new" > "$tmp/new2"
    mv "$tmp/new2" "$tmp/new"
    # The lines outside the replaced section, to check after the write that nothing else was dropped.
    awk -v h="$heading" '{ t = $0; sub(/[[:space:]]+$/, "", t) } t == h { in_s = 1; next } in_s && /^## / { in_s = 0 } !in_s && NF { print }' "$tmp/body" > "$tmp/keep"
  fi
  # A question another session settled (a ticked --tick item) gets no second answer: none of the lines is added.
  local decision settled="$skipped" present=""
  for decision in ${decisions[@]+"${decisions[@]}"}; do
    if grep -qxF -- "$decision" "$tmp/new"; then present+="${present:+$'\n'}$decision"
    elif [ -z "$settled" ]; then
      # C.UTF-8: under LC_ALL=C tolower leaves capitals outside ASCII unchanged.
      LC_ALL=C.UTF-8 DECISION_NAMES="$decision_names" awk -v line="$decision" '
        function decisions(s) {
          if (s ~ /^## +Decisions[[:space:]]*$/) return 1
          if (s !~ /^## /) return 0
          sub(/^## +/, "", s); sub(/[[:space:]]+$/, "", s)
          return tolower(s) in own
        }
        BEGIN { n = split(ENVIRON["DECISION_NAMES"], w, "\n"); for (i = 1; i <= n; i++) if (w[i] != "") own[tolower(w[i])] = 1 }
        { a[NR] = $0 }
        END {
          h = 0
          for (i = 1; i <= NR; i++) if (decisions(a[i])) { h = i; break }
          if (!h) { for (i = 1; i <= NR; i++) print a[i]; if (NR && a[NR] != "") print ""; print "## Decisions"; print line; exit }
          e = NR + 1
          for (i = h + 1; i <= NR; i++) if (a[i] ~ /^## /) { e = i; break }
          p = e - 1
          while (p > h && a[p] ~ /^[[:space:]]*$/) p--
          for (i = 1; i <= p; i++) print a[i]
          print line
          for (i = p + 1; i <= NR; i++) print a[i]
        }' "$tmp/new" > "$tmp/new2"
      mv "$tmp/new2" "$tmp/new"
    fi
  done
  [ -z "$present" ] || skipped="$present"
}

verify() {  # the change is in the re-read body
  read_body
  local t
  if [ -n "$section" ]; then
    grep -qxF -- "$heading" "$tmp/body" || return 1
    while IFS= read -r t; do grep -qxF -- "$t" "$tmp/body" || return 1; done < "$tmp/keep"
  fi
  local keep=0
  for t in ${decisions[@]+"${decisions[@]}"}; do
    grep -qxF -- "$t" "$tmp/body" || return 1
    case "$t" in *"(draft)"*"$draft"*) keep=$((keep + 1)) ;; esac
  done
  [ "$(drafts_in)" -le "$keep" ] || return 1
  for t in ${ticks[@]+"${ticks[@]}"}; do
    grep -E '^[[:space:]]*- \[[xX]\]' "$tmp/body" | grep -qF -- "$t" || return 1
  done
}

report_skipped() {
  [ -n "$skipped" ] || return 0
  local l
  while IFS= read -r l; do echo "already decided elsewhere: $l"; done <<<"$skipped"
  [ -z "$theirs" ] || echo "their answer: $theirs"
}

for attempt in 1 2 3 4 5; do
  read_body
  apply
  if cmp -s "$tmp/body" "$tmp/new"; then
    report_skipped
    exit 0
  fi
  gh_t api -X PATCH "repos/$repo/issues/$num" -F "body=@$tmp/new" >/dev/null || die "could not write the body of $ref; check gh auth"
  sleep "${OPTIVEM_BODY_SETTLE:-2}"   # let a racing write that landed after ours show up in the re-read
  if verify; then
    report_skipped
    echo "recorded: $ref"
    exit 0
  fi
  sleep $(( attempt * ${OPTIVEM_BODY_SETTLE:-2} ))   # back off before re-reading and re-applying on a conflict
done
check_moved
die "the change to $ref is not in its body after 5 attempts (another session may be writing it; the ref is not transferred); re-read the issue and run it again"
