#!/usr/bin/env bash
# Edit an issue body with less risk when two sessions may write at once (optivem/claude-skills#319): re-read the body,
# apply the one-line change, PATCH, wait briefly (OPTIVEM_BODY_SETTLE seconds, default 2), re-read and check the change
# is still there; if a racing write overwrote it, re-apply it (one retry). GitHub has no compare-and-swap on bodies, so
# two writes in the very instant between one's read and its PATCH can still race; a lost line is detected and
# re-written, not prevented. refine, implement and create use it wherever they write a `## Decisions` line or
# tick an `## Open questions` checkbox, never a hand-made read-modify-write PATCH. The body is normalised to LF line endings.
#
# Usage: issue-body.sh <owner/repo#N> [--draft "<question text>"] [--decision "<line>"] [--tick "<question text>"]...
#   --draft "<text>"     first remove every draft decision line (`- (draft) ...`) that contains <text>: a debate's
#                        current leaning is written as `--draft <q> --decision "- (draft) <q>: <leaning>"` and replaced
#                        the same way by the next leaning or the final answer (optivem/claude-skills#529)
#   --decision "<line>"  append the line (a `- ...` bullet) at the end of the `## Decisions` section (added at the end of
#                        the body when there is none)
#   --tick "<text>"      tick the one open `- [ ]` item whose line contains <text> (repeatable)
# Another session may have decided it first: a decision line already in the body, or a --tick item already ticked, prints
# `already decided elsewhere: <the line>` and the write is skipped (exit 0, nothing of the other session is overwritten).
# Prints `recorded: <ref>` after a verified write. Fails (exit 1) when --tick matches no item or several, or when the
# change is not in the body after the retry.
# Exit codes: 0 ok (written, or already decided elsewhere), 1 error, 2 bad arguments.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { echo 'Usage: issue-body.sh <owner/repo#N> [--draft "<question text>"] [--decision "<line>"] [--tick "<question text>"]...' >&2; exit 2; }
die() { echo "optivem: $*" >&2; exit 1; }

ref="" decision="" draft="" ticks=()
while [ $# -gt 0 ]; do
  case "$1" in
    --decision) [ -n "${2:-}" ] || usage; decision="$(printf '%s' "$2" | tr -d '\r')"; shift 2 ;;
    --tick) [ -n "${2:-}" ] || usage; ticks+=("$2"); shift 2 ;;
    --draft) [ -n "${2:-}" ] || usage; draft="$2"; shift 2 ;;
    -h|--help|-*) usage ;;
    *) if [ -z "$ref" ]; then ref="$1"; else usage; fi; shift ;;
  esac
done
[ -n "$ref" ] || usage
[ -n "$decision" ] || [ -n "$draft" ] || [ "${#ticks[@]}" -gt 0 ] || usage
case "$ref" in
  */*#[0-9]*) repo="${ref%#*}"; num="${ref##*#}" ;;
  *) die "'$ref' is not <owner/repo>#<N>" ;;
esac
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# A transferred issue: the old ref redirects, so reads return the new issue and a write to the old ref does not stick (optivem/claude-skills#576).
check_moved() {
  local url want; url="$(gh api "repos/$repo/issues/$num" --jq .html_url 2>/dev/null | tr -d "\r")" || return 0
  want="/$repo/issues/$num"
  case "${url,,}" in *"${want,,}") return 0 ;; esac
  case "$url" in https://*/issues/*) ;; *) return 0 ;; esac
  local rest="${url#*github.com/}"
  die "$ref was transferred: it now lives at ${rest%/issues/*}#${rest##*/} ($url); use that ref"
}
check_moved

read_body() { gh api "repos/$repo/issues/$num" --jq '.body // ""' | tr -d '\r' > "$tmp/body" || die "could not read $ref; check gh auth and the ref"; }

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
  if [ -n "$decision" ]; then
    if grep -qxF -- "$decision" "$tmp/new"; then skipped="$decision"
    elif [ -n "$skipped" ]; then :   # its question was settled elsewhere: don't add a second answer
    else
      awk -v line="$decision" '
        { a[NR] = $0 }
        END {
          h = 0
          for (i = 1; i <= NR; i++) if (a[i] ~ /^## +Decisions[[:space:]]*$/) { h = i; break }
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
  fi
}

verify() {  # the change is in the re-read body
  read_body
  local t
  [ -z "$decision" ] || grep -qxF -- "$decision" "$tmp/body" || return 1
  local keep=0; case "$decision" in *"(draft)"*"$draft"*) keep=1 ;; esac
  [ "$(drafts_in)" -le "$keep" ] || return 1
  for t in ${ticks[@]+"${ticks[@]}"}; do
    grep -E '^[[:space:]]*- \[[xX]\]' "$tmp/body" | grep -qF -- "$t" || return 1
  done
}

for attempt in 1 2; do
  read_body
  apply
  if cmp -s "$tmp/body" "$tmp/new"; then
    [ -z "$skipped" ] || { echo "already decided elsewhere: $skipped"; [ -z "$theirs" ] || echo "their answer: $theirs"; }
    exit 0
  fi
  gh api -X PATCH "repos/$repo/issues/$num" -F "body=@$tmp/new" >/dev/null || die "could not write the body of $ref; check gh auth"
  sleep "${OPTIVEM_BODY_SETTLE:-2}"   # let a racing write that landed after ours show up in the re-read
  if verify; then
    [ -z "$skipped" ] || { echo "already decided elsewhere: $skipped"; [ -z "$theirs" ] || echo "their answer: $theirs"; }
    echo "recorded: $ref"
    exit 0
  fi
done
check_moved
die "the change to $ref is not in its body after a retry (another session may be writing it; the ref is not transferred); re-read the issue and run it again"
