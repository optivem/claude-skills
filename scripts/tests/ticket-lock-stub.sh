#!/usr/bin/env bash
# The git-reference part of a `gh` stub for tests of ticket-lock.sh and its callers (optivem/claude-skills#1084): the
# references live in the bare repo $LOCK_GIT (made on first use), so creating one is as atomic as on GitHub.
# A test's gh stub hands it every git call: case "$*" in *"/git/"*) exec bash <this file> "$@" ;; esac
# STUB_LOCK_FAIL=read|commit|create|list  that call fails; blocked: a reference create or delete is blocked by the session;
# hang-create|hang-delete: that call is done, then never answers. STUB_BARRIER=<n>  a reference create waits for n of them.
set -uo pipefail
d="${LOCK_GIT:?}"
[ -d "$d" ] || git init -q --bare "$d" 2>/dev/null
g() { git --git-dir="$d" "$@"; }
filter="" method=GET path="" fields=()
while [ $# -gt 0 ]; do case "$1" in
  api|--paginate) shift ;; -H) shift 2 ;; --jq) filter="$2"; shift 2 ;; -X) method="$2"; shift 2 ;;
  -f|-F) fields+=("$2"); shift 2 ;; *) path="$1"; shift ;; esac; done
[ "$method" != GET ] || [ ${#fields[@]} -eq 0 ] || method=POST
field() { local f; for f in "${fields[@]}"; do case "$f" in "$1="*) printf '%s' "${f#*=}"; return ;; esac; done; }
out() { if [ -n "$filter" ]; then jq -r "$filter"; else cat; fi; }
fail() { echo "gh: ${2:-Server Error} (HTTP ${1:-502})" >&2; exit 1; }
[ -z "${STUB_LOCK_CALLS:-}" ] || printf '%s %s\n' "$method" "$path" >> "$STUB_LOCK_CALLS"
p="${path#repos/*/*/git/}"
case "$method $p" in
  "GET matching-refs/"*)
    [ "${STUB_LOCK_FAIL:-}" != read ] && { [ "${STUB_LOCK_FAIL:-}" != list ] || [ "$p" != matching-refs/optivem/locks/ ]; } || fail
    g for-each-ref --format='%(refname) %(objectname)' "refs/${p#matching-refs/}" \
      | jq -Rn '[inputs | split(" ") | {ref: .[0], object: {sha: .[1]}}]' | out ;;
  "GET commits/"*) [ "${STUB_LOCK_FAIL:-}" != commit ] || fail
    g cat-file commit "${p#commits/}" | sed '1,/^$/d' | jq -Rs '{message: .}' | out ;;
  "POST trees") blob="$(printf '%s' "$(field 'tree[][content]')" | g hash-object -w --stdin)"
    printf '100644 blob %s\tlock\n' "$blob" | g mktree | jq -R '{sha: .}' | out ;;
  "POST commits")
    a="$(field 'author[date]')" who="t <t@t>" at="$(date +%s)"
    [ -z "$a" ] || { who="$(field 'author[name]') <$(field 'author[email]')>"; at="$(date -d "$a" +%s)"; }
    printf 'tree %s\nauthor %s %s +0000\ncommitter %s %s +0000\n\n%s' "$(field tree)" "$who" "$at" "$who" "$at" "$(field message)" \
      | g hash-object -t commit -w --stdin | jq -R '{sha: .}' | out ;;
  "POST refs") [ "${STUB_LOCK_FAIL:-}" != create ] || fail 403 'Resource not accessible'
    [ "${STUB_LOCK_FAIL:-}" != blocked ] || fail 403 'sessions are bound to their configured repositories'
    ref="$(field ref)" sha="$(field sha)"
    if [ -n "${STUB_BARRIER:-}" ]; then
      mkdir -p "$d/barrier"; : > "$d/barrier/$$"
      for _ in $(seq 600); do [ "$(ls "$d/barrier" | wc -l)" -ge "$STUB_BARRIER" ] && break; sleep 0.05; done
    fi
    if [ -n "${STUB_OVERTAKE:-}" ]; then g update-ref "${ref%/*}/$STUB_OVERTAKE" "$(cat "$d/overtake")"; fi
    for _ in $(seq 100); do
      if g update-ref "$ref" "$sha" 0000000000000000000000000000000000000000 2>/dev/null; then
        [ "${STUB_LOCK_FAIL:-}" != hang-create ] || exec sleep 60
        jq -n --arg r "$ref" '{ref: $r}' | out; exit 0
      fi
      ! g show-ref -q --verify "$ref" || fail 422 'Reference already exists'
      sleep 0.05
    done
    fail ;;
  "DELETE refs/"*) g update-ref -d "$p"; [ "${STUB_LOCK_FAIL:-}" != hang-delete ] || exec sleep 60 ;;
  *) echo "gh stub: unexpected $method $path" >&2; exit 1 ;;
esac
