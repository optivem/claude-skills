#!/usr/bin/env bash
# Migration: tickets an earlier plugin run labelled `deferred` become `stuck` (optivem/claude-skills#655, from #624)
# Called by migrate.sh as: 003-deferred-to-stuck.sh check|show|apply <owner/repo> <clone>
# The plugin used to label a ticket it could not work `deferred` and now sets `stuck`; the user's own deferrals keep
# `deferred`. A ticket counts as the plugin's when its latest `deferred` label event has a comment by the same account
# starting with "Not refined", "Deferred" or "Parked" within 10 minutes of it (the plugin writes label and comment
# together). Only open tickets. apply swaps the label (`stuck` added, `deferred` removed), comments
# `Relabelled deferred -> stuck (plugin migration)` (prework.sh reads that comment so the removal is not taken for the
# user's) and lists the tickets for the user. check: exit 0 pending, 1 none, 3 error.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$here/lib.sh"
cmd="${1:?usage: 003-deferred-to-stuck.sh check|show|apply <owner/repo> <clone>}" repo="${2:?owner/repo}"

rows="$(ghs api -X GET --paginate "repos/$repo/issues" -f state=open -f labels=deferred -f per_page=100 \
  --jq '.[] | select(.pull_request | not) | "\(.number)\t\(.title)"')" \
  || { echo "could not list the deferred tickets of $repo" >&2; exit 3; }

found=()  # "<number>\t<title>" of each ticket the plugin deferred
while IFS=$'\t' read -r n title; do
  [ -n "$n" ] || continue
  ev="$(ghs api --paginate "repos/$repo/issues/$n/events?per_page=100" \
    --jq '[.[] | select(.event == "labeled" and (.label.name | ascii_downcase) == "deferred")] | .[] | "\(.created_at)\t\(.actor.login)"')" \
    || { echo "could not read the events of $repo#$n" >&2; exit 3; }
  [ -n "$ev" ] || continue
  at="$(tail -n 1 <<<"$ev" | cut -f1)"; actor="$(tail -n 1 <<<"$ev" | cut -f2)"
  cm="$(ghs api --paginate "repos/$repo/issues/$n/comments?per_page=100" \
    --jq '.[] | select(.body | test("^[[:space:]]*(Not refined|Deferred|Parked)"; "i")) | "\(.created_at)\t\(.user.login)"')" \
    || { echo "could not read the comments of $repo#$n" >&2; exit 3; }
  t0="$(date -u -d "$at" +%s 2>/dev/null)" || continue
  while IFS=$'\t' read -r ct cu; do
    [ -n "$ct" ] && [ "$cu" = "$actor" ] || continue
    t1="$(date -u -d "$ct" +%s 2>/dev/null)" || continue
    d=$((t1 - t0)); [ "$d" -ge 0 ] || d=$((-d))
    if [ "$d" -le 600 ]; then found+=("$n"$'\t'"$title"); break; fi
  done <<<"$cm"
done <<<"$rows"

case "$cmd" in
  check)
    [ "${#found[@]}" -gt 0 ] || exit 1
    echo "${#found[@]} ticket(s) the plugin deferred: $(for f in "${found[@]}"; do printf '#%s ' "${f%%$'\t'*}"; done | sed 's/ $//')" ;;
  show)
    for f in "${found[@]}"; do echo "relabel #${f%%$'\t'*} deferred -> stuck: ${f#*$'\t'}"; done ;;
  apply)
    for f in "${found[@]}"; do
      n="${f%%$'\t'*}"
      ghs api -X POST "repos/$repo/issues/$n/labels" -f 'labels[]=stuck' >/dev/null \
        && ghs api -X DELETE "repos/$repo/issues/$n/labels/deferred" >/dev/null \
        && ghs api -X POST "repos/$repo/issues/$n/comments" -f body='Relabelled deferred → stuck (plugin migration): the plugin deferred it, and it now sets `stuck`. Refine takes it from here.' >/dev/null \
        || { echo "could not relabel $repo#$n" >&2; exit 3; }
      echo "relabelled $repo#$n deferred -> stuck: ${f#*$'\t'}"
    done ;;
esac
exit 0
