#!/usr/bin/env bash
# Edit an issue body with less risk when two sessions may write at once (optivem/claude-skills#319): re-read the body,
# apply the one-line change, PATCH, wait briefly (OPTIVEM_BODY_SETTLE seconds, default 2), re-read and check the change
# is still there; if a racing write overwrote it, re-apply it (up to 5 attempts, with a growing backoff). GitHub has no compare-and-swap on bodies, so
# two writes in the very instant between one's read and its PATCH can still race; a lost line is detected and
# re-written, not prevented. refine, implement and create use it wherever they write a `## Decisions` line or
# tick an `## Open questions` checkbox, never a hand-made read-modify-write PATCH. The body is normalised to LF line endings.
#
# Usage: issue-body.sh <owner/repo#N> [--draft "<question text>"] [--decision "<line>"]... [--tick "<question text>"]...
#                      [--later "<question text>"]... [--append-section <file>]
#                      [--mockup-comment "<text>"]... [--mockup-result "<text>" --mockup-note "<outcome>: <what>"]...
#   --later "<text>"     the user answered "later" (repeatable; optivem/claude-skills#1073): mark the one open `- [ ]` item
#                        under `## Open questions` that contains <text> with `(later <date>)`, or add `- [ ] <text> (later
#                        <date>)` there (the section added when missing). It stays open, nothing goes under `## Decisions`:
#                        next-refine.sh lists the ticket as waiting. An item already ticked: `already decided elsewhere`
#   --mockup-comment "<text>"  the user's comment on a mockup (repeatable; optivem/claude-skills#1144): add the line
#                        `- [ ] Mockup comment (<date>): <text>` under `## Mockup` (added when missing), status `draft`.
#                        A `## Mockup` section written by --append-section with a draft status keeps these lines
#   --mockup-result "<comment text>" --mockup-note "<changed|not done|failed>: <what>"   (pairs, repeatable) what the
#                        revision did with the one open comment containing the text: `changed` and `not done` tick it and
#                        append `- Changed: <what>` / `- Not done: <why>`; `failed` leaves it open, to be tried again, and
#                        appends `- Revision failed (<date>): <why>`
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
usage() { echo 'Usage: issue-body.sh <owner/repo#N> [--draft "<question text>"] [--decision "<line>"]... [--tick "<question text>"]... [--later "<question text>"]... [--append-section <file>] [--mockup-comment "<text>"]... [--mockup-result "<text>" --mockup-note "<changed|not done|failed>: <what>"]...' >&2; exit 2; }
die() { echo "optivem: $*" >&2; exit 1; }

ref="" decisions=() draft="" section="" ticks=() laters=() comments=() results=() notes=()
one_line() { printf '%s' "$1" | tr -d '\r' | tr '\n' ' '; }
while [ $# -gt 0 ]; do
  case "$1" in
    --decision) [ -n "${2:-}" ] || usage; decision="$(printf '%s' "$2" | tr -d '\r')"
      printf '%s\n' ${decisions[@]+"${decisions[@]}"} | grep -qxF -- "$decision" || decisions+=("$decision")   # the same line twice is written once
      shift 2 ;;
    --tick) [ -n "${2:-}" ] || usage; ticks+=("$2"); shift 2 ;;
    --later) [ -n "${2:-}" ] || usage; laters+=("$(printf '%s' "$2" | tr -d '\r')"); shift 2 ;;
    --draft) [ -n "${2:-}" ] || usage; draft="$2"; shift 2 ;;
    --mockup-comment) [ -n "${2:-}" ] || usage; comments+=("$(one_line "$2")"); shift 2 ;;
    --mockup-result) [ -n "${2:-}" ] || usage; results+=("$(one_line "$2")"); shift 2 ;;
    --mockup-note) [[ "${2:-}" =~ ^(changed|not\ done|failed):[[:space:]]*[^[:space:]] ]] || usage; notes+=("$(one_line "$2")"); shift 2 ;;
    --append-section) [ -n "${2:-}" ] || usage; section="$2"; shift 2 ;;
    -h|--help|-*) usage ;;
    *) if [ -z "$ref" ]; then ref="$1"; else usage; fi; shift ;;
  esac
done
[ -n "$ref" ] || usage
[ "${#results[@]}" -eq "${#notes[@]}" ] || usage
[ "${#decisions[@]}" -gt 0 ] || [ -n "$draft" ] || [ -n "$section" ] || [ "${#ticks[@]}" -gt 0 ] || [ "${#laters[@]}" -gt 0 ] \
  || [ "${#comments[@]}" -gt 0 ] || [ "${#results[@]}" -gt 0 ] || usage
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
for t in ${laters[@]+"${laters[@]}"}; do added+=("question" "$t"); done
for t in ${comments[@]+"${comments[@]}"} ${notes[@]+"${notes[@]}"}; do added+=("mockup comment" "$t"); done
[ -z "$section" ] || added+=("section" "$(cat "$tmp/section")")
[ "${#added[@]}" -eq 0 ] || check_public_text "$repo" . "${added[@]}" || exit 1

# The repo's own names for `## Decisions` and `## Open questions` (the `headings` setting, optivem/claude-skills#1071), one per line: from the
# current directory's clone when it is the ticket's repo, else that repo's clone (workspace.sh, from any folder). With no
# clone found only the user settings count, said as a `note:` line (answers.sh passes those on), never silently.
decision_names="" question_names=""
if [ "${#decisions[@]}" -gt 0 ] || [ "${#laters[@]}" -gt 0 ]; then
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
  [ -n "$cl" ] || echo "note: no clone of $repo found ($why), so its own settings were not read: headings are from the user settings only; check $ref for a second Decisions or Open questions heading" >&2
  th="$(ticket_headings "${cl:-$tmp}")" || die "could not read the headings setting"
  decision_names="$(jqr '.decisions // [] | .[] | select(test("[^[:space:]]"))' <<<"$th")"
  question_names="$(jqr '.openQuestions // [] | .[] | select(test("[^[:space:]]"))' <<<"$th")"
fi
today="$(date +%F)"

read_body() { gh_t api "repos/$repo/issues/$num" --jq '.body // ""' | tr -d '\r' > "$tmp/body" || die "could not read $ref; check gh auth and the ref"; }

drafts_out() { awk -v t="$draft" '!($0 ~ /^[[:space:]]*- \(draft\) / && index($0, t))'; }
drafts_in() { awk -v t="$draft" 't != "" && $0 ~ /^[[:space:]]*- \(draft\) / && index($0, t) { n++ } END { print n + 0 }' "$tmp/body"; }

# --later: $tmp/new with the question $1 marked; exit 3: several open items contain it, 4: it is ticked, 5: already marked.
mark_later() {
  LC_ALL=C.UTF-8 T="$1" D="$today" NAMES="$question_names" awk '
    function questions(s,  r, n) {
      r = tolower(s)
      if (!sub(/^##+[ \t]*/, "", r) && !sub(/^[*][*][ \t]*/, "", r)) return 0
      for (n in own) if (index(r, n) == 1) return 1
      return 0
    }
    BEGIN { own["open questions"] = 1; n = split(ENVIRON["NAMES"], w, "\n"); for (i = 1; i <= n; i++) if (w[i] != "") own[tolower(w[i])] = 1
            t = ENVIRON["T"]; mark = " (later " ENVIRON["D"] ")" }
    { a[NR] = $0 }
    END {
      for (i = 1; i <= NR; i++) {
        if (questions(a[i])) { in_q = 1; if (!h) h = i; continue }
        if (a[i] ~ /^#+[ \t]/ || a[i] ~ /^[*][*][^*]+[*][*]:?[ \t]*$/) { in_q = 0; continue }
        if (!in_q) continue
        if (h && a[i] !~ /^[ \t]*$/) last = i
        if (index(a[i], t) && a[i] ~ /^[ \t]*[-*][ \t]+\[ \]/) { m++; at = i }
        if (index(a[i], t) && a[i] ~ /^[ \t]*[-*][ \t]+\[[xX]\]/) ticked = 1
      }
      if (m > 1) exit 3
      if (!m && ticked) exit 4
      if (m && a[at] ~ /\(later [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\)[ \t]*$/) exit 5
      if (m) { sub(/[ \t]+$/, "", a[at]); a[at] = a[at] mark }
      for (i = 1; i <= NR; i++) {
        print a[i]
        if (!m && h && i == (last ? last : h)) { if (!last) print ""; print "- [ ] " t mark }
      }
      if (!m && !h) { if (NR && a[NR] != "") print ""; print "## Open questions"; print "- [ ] " t mark }
    }' "$tmp/new" > "$tmp/new2"
}

# The mockup comments (optivem/claude-skills#1144): $tmp/new with the `## Mockup` section changed. $1 = add | result | keep.
# C = the comment's text, O = the outcome and note, D = today, K = the file of comment lines a draft section must keep.
# Exit 3: several open comments contain the text, 4: none does.
mockup_edit() {
  LC_ALL=C.UTF-8 M="$1" C="${2:-}" O="${3:-}" D="$today" K="$tmp/comments" awk '
    function open_(s) { return s ~ /^- \[ \] Mockup comment \(/ }
    function stem(s) { sub(/^- \[[ xX]\] /, "", s); sub(/ - (Changed|Not done|Revision failed \([0-9-]+\)): .*$/, "", s); return s }
    function said(s) { s = stem(s); sub(/^Mockup comment \([0-9-]+\): /, "", s); return s }
    { a[NR] = $0 }
    END {
      for (i = 1; i <= NR; i++) {
        t = a[i]; sub(/[ \t]+$/, "", t)
        if (!h && t == "## Mockup") { h = i; e = NR + 1; continue }
        if (h && e > NR && i > h && t ~ /^## /) e = i
      }
      m = ENVIRON["M"]; c = ENVIRON["C"]
      if (h) for (i = h + 1; i < e; i++) {
        if (a[i] !~ /^[ \t]*$/) { last = i; if (!first) first = i }
        if (m == "result" && index(a[i], "Mockup comment (") && index(said(a[i]), c)) {
          if (open_(a[i])) { n++; at = i } else if (a[i] ~ /^- \[[xX]\]/) ticked = 1
        }
        if (m == "add" && open_(a[i]) && said(a[i]) == c) have = 1
      }
      if (m == "result") {
        if (n > 1) exit 3
        if (!n) { if (!ticked) exit 4 }
        else {
          o = ENVIRON["O"]; why = o; sub(/^[^:]*:[ \t]*/, "", why)
          s = stem(a[at])
          if (o ~ /^changed:/) a[at] = "- [x] " s " - Changed: " why
          else if (o ~ /^not done:/) a[at] = "- [x] " s " - Not done: " why
          else a[at] = "- [ ] " s " - Revision failed (" ENVIRON["D"] "): " why
        }
      }
      if (m == "add" && !have) {
        line = "- [ ] Mockup comment (" ENVIRON["D"] "): " c
        if (h && first && a[first] ~ /^Mockup status:/) a[first] = "Mockup status: draft"
        else if (h) { a[h] = a[h] "\n\nMockup status: draft" }
      }
      for (i = 1; i <= NR; i++) {
        print a[i]
        if (m == "add" && !have && h && i == (last ? last : h)) print line
      }
      if (m == "add" && !have && !h) { if (NR && a[NR] != "") print ""; print "## Mockup\n\nMockup status: draft\n" line }
    }' "$tmp/new" > "$tmp/new2"
}

# A draft `## Mockup` section about to replace the old one takes the old comment lines it does not hold.
keep_comments() {
  [ "$heading" = "## Mockup" ] && grep -q '^Mockup status: draft' "$tmp/section" || return 0
  cp "$tmp/section" "$tmp/section.new"
  local l stem
  while IFS= read -r l; do
    stem="${l#- \[?\] }"; stem="${stem%% - Changed: *}"; stem="${stem%% - Not done: *}"; stem="${stem%% - Revision failed (*}"
    grep -qF -- "$stem" "$tmp/section.new" || printf '%s\n' "$l" >> "$tmp/section.new"
  done < <(awk '{ t = $0; sub(/[ \t]+$/, "", t) } t == "## Mockup" { s = 1; next } s && /^## / { exit } s && /^- \[[ xX]\] Mockup comment \(/' "$tmp/new")
}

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
  for t in ${laters[@]+"${laters[@]}"}; do
    local lrc=0
    mark_later "$t" || lrc=$?
    case "$lrc" in
      0) mv "$tmp/new2" "$tmp/new" ;;
      3) die "several open questions of $ref contain '$t': use more of the question's text" ;;
      4) skipped+="${skipped:+$'\n'}$(grep -E '^[[:space:]]*[-*] \[[xX]\]' "$tmp/new" | grep -F -m1 -- "$t")" ;;
      5) echo "already marked later: $t" ;;
      *) die "could not mark '$t' as later in $ref (awk exit $lrc)" ;;
    esac
  done
  if [ -n "$section" ]; then
    # Replace the section with the same heading (up to the next `## ` heading), else append it after a blank line.
    cp "$tmp/section" "$tmp/section.new"
    keep_comments
    awk -v h="$heading" -v f="$tmp/section.new" '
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
  local k crc
  for t in ${comments[@]+"${comments[@]}"}; do
    mockup_edit add "$t" || die "could not add the mockup comment to $ref (awk failed)"
    mv "$tmp/new2" "$tmp/new"
  done
  for k in ${results[@]+"${!results[@]}"}; do
    crc=0; mockup_edit result "${results[k]}" "${notes[k]}" || crc=$?
    case "$crc" in
      0) mv "$tmp/new2" "$tmp/new" ;;
      3) die "several open mockup comments of $ref contain '${results[k]}': use more of the comment's text" ;;
      4) die "no mockup comment of $ref contains '${results[k]}'" ;;
      *) die "could not record the revision on $ref (awk exit $crc)" ;;
    esac
  done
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
  for t in ${comments[@]+"${comments[@]}"} ${results[@]+"${results[@]}"}; do
    grep -F -- "Mockup comment (" "$tmp/body" | grep -qF -- "$t" || return 1
  done
  for t in ${notes[@]+"${notes[@]}"}; do
    grep -F -- "Mockup comment (" "$tmp/body" | grep -qF -- ": ${t#*: }" || return 1
  done
  local keep=0
  for t in ${decisions[@]+"${decisions[@]}"}; do
    grep -qxF -- "$t" "$tmp/body" || return 1
    case "$t" in *"(draft)"*"$draft"*) keep=$((keep + 1)) ;; esac
  done
  [ "$(drafts_in)" -le "$keep" ] || return 1
  for t in ${ticks[@]+"${ticks[@]}"}; do
    grep -E '^[[:space:]]*- \[[xX]\]' "$tmp/body" | grep -qF -- "$t" || return 1
  done
  for t in ${laters[@]+"${laters[@]}"}; do   # marked, or answered in the meantime
    grep -F -- "$t" "$tmp/body" | grep -qE '^[[:space:]]*[-*] +\[([xX]\]| \].*\(later [0-9-]{10}\)[[:space:]]*$)' || return 1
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
