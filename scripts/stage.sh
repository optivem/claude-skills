#!/usr/bin/env bash
# The stage indicator for the Claude Code status line (optivem/claude-skills#332): /optivem:triage, /optivem:refine,
# /optivem:implement and /optivem:unblock record which stage runs in ~/.claude/optivem-stage.json (one file per computer),
# and `segment` prints it for the status line: `optivem: refine · 3/7 tickets` while a stage runs, then
# `optivem: last: triage, 2h ago` once it ended. A stage still marked running after 12 hours (a run that died before
# its end) shows as last. Unblock counts questions and human tickets, not tickets: `optivem: unblock · 3/7`
# (optivem/claude-skills#591). Always exits 0 for segment, so the status line never breaks.
#
# Usage: stage.sh start <stage> [<done>/<total>]   a stage starts (triage, refine, implement, unblock)
#        stage.sh progress <done>/<total>          progress of the running stage, shown as "<done>/<total> tickets" (unblock: "<done>/<total>")
#        stage.sh end                              the running stage ended: it becomes the last finished run
#        stage.sh segment                          the status-line text (empty when nothing was recorded)
#        stage.sh statusline-command               the statusLine command for ~/.claude/settings.json: it finds the
#                                                  installed plugin copy itself, so a plugin update does not break it
#        stage.sh --file                           print the state file's path
case "${1:-}" in
  -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 0 ;;
esac
file="$HOME/.claude/optivem-stage.json"
now() { date -u +%s; }

read_state() { [ -s "$file" ] && jq -c . "$file" 2>/dev/null || echo '{}'; }
write_state() {  # $1 jq filter applied to the current state, then the args
  local f="$1" tmp; shift
  mkdir -p "$(dirname "$file")" || exit 1
  tmp="$file.$$"
  read_state | jq -c "$@" "$f" > "$tmp" && mv -f "$tmp" "$file"
}
progress_ok() { case "$1" in [0-9]*/[0-9]*) [ -z "${1//[0-9\/]/}" ] ;; *) return 1 ;; esac; }
ago() {  # seconds -> "5 min", "2h", "3d"
  local s="$1"
  if [ "$s" -lt 60 ]; then echo "just now"
  elif [ "$s" -lt 3600 ]; then echo "$((s / 60)) min ago"
  elif [ "$s" -lt 172800 ]; then echo "$((s / 3600))h ago"
  else echo "$((s / 86400))d ago"; fi
}

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  --file) echo "$file" ;;
  start)
    case "${1:-}" in triage|refine|implement|unblock) ;; *) echo "stage.sh: start needs triage, refine, implement or unblock" >&2; exit 2 ;; esac
    p="${2:-}"; [ -z "$p" ] || progress_ok "$p" || { echo "stage.sh: progress must be <done>/<total>" >&2; exit 2; }
    command -v jq >/dev/null 2>&1 || exit 0
    write_state '.current = {stage: $s, progress: (if $p == "" then null else $p end), started: $t}' \
      --arg s "$1" --arg p "$p" --argjson t "$(now)" ;;
  progress)
    progress_ok "${1:-}" || { echo "stage.sh: progress must be <done>/<total>" >&2; exit 2; }
    command -v jq >/dev/null 2>&1 || exit 0
    write_state 'if .current then .current.progress = $p else . end' --arg p "$1" ;;
  end)
    command -v jq >/dev/null 2>&1 || exit 0
    write_state 'if .current then .last = {stage: .current.stage, ended: $t} | del(.current) else . end' --argjson t "$(now)" ;;
  segment)
    command -v jq >/dev/null 2>&1 || exit 0
    [ -s "$file" ] || exit 0
    IFS='|' read -r cs cp ct ls lt < <(jq -r '[.current.stage // "", .current.progress // "", .current.started // "",
      .last.stage // "", .last.ended // ""] | map(tostring) | join("|")' "$file" 2>/dev/null | tr -d '\r') || exit 0
    t="$(now)"
    # A stage running for more than 12 hours died before its end: show it as the last run.
    if [ -n "$cs" ] && [ -n "$ct" ] && [ $((t - ct)) -gt 43200 ]; then ls="$cs"; lt="$ct"; cs=""; fi
    if [ -n "$cs" ]; then
      if [ -z "$cp" ]; then echo "optivem: $cs"; elif [ "$cs" = unblock ]; then echo "optivem: $cs · $cp"; else echo "optivem: $cs · $cp tickets"; fi
    elif [ -n "$ls" ] && [ -n "$lt" ]; then
      echo "optivem: last: $ls, $(ago $((t - lt)))"
    fi
    exit 0 ;;
  statusline-command)
    # Single quotes: the glob and $HOME expand when the status line runs, not now.
    # shellcheck disable=SC2016
    echo 'bash -c '"'"'for s in "$HOME"/.claude/plugins/cache/*/optivem/*/scripts/stage.sh; do [ -f "$s" ] && exec bash "$s" segment; done'"'" ;;
  *) echo "stage.sh: unknown command: ${cmd:-<none>} (start, progress, end, segment, statusline-command)" >&2; exit 2 ;;
esac
