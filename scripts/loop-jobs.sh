#!/usr/bin/env bash
# Register, list and remove the three scheduled loop jobs of a clone (optivem/claude-skills#560): triage, refine and
# implement, each a local scheduled job that runs the loop runner (loop.sh, through its optivem-loop launcher), which
# starts Claude only when the loop's queue has work.
#
# Usage: loop-jobs.sh install [-C <clone>] [--print]   register (or re-register) the three jobs of the clone
#        loop-jobs.sh list                            list every installed optivem loop job on this computer
#        loop-jobs.sh remove [-C <clone>] [--print]   remove the clone's three jobs
#   -C <clone>   the repo the jobs run in (default: the current directory)
#   --print      print the scheduler entries (and commands) instead of registering or removing them
# Intervals: the loopMinutes setting (loopMinutes.triage, .refine, .implement; minutes; defaults 1440, 60, 15). A
# multiple of 1440 runs daily at 06:00, a multiple of 60 (up to 23 hours) hourly, a divisor of 60 every N minutes;
# any other value is refused. A failing crontab, schtasks or settings read stops with its cause (exit 1).
# Windows (Git Bash): Task Scheduler tasks \optivem\<loop>-<repo>, run by conhost --headless so no window opens.
# macOS/Linux: crontab lines ending in "# optivem-loop <loop> <clone>", with the PATH of the installing shell.
# Installing again replaces the clone's jobs (schtasks /F; the cron lines are rewritten), so no job is doubled.
# Exit codes: 0 ok, 1 the scheduler or the launcher failed, 2 bad arguments.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
usage() { sed -n '6,11p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
fail() { echo "optivem loop-jobs: $*" >&2; exit 1; }
# Overridable for scripts/tests/loop-jobs.test.sh: the OS, the scheduler commands, bash.exe and the launcher folder.
os="${OPTIVEM_LOOP_OS:-}"
if [ -z "$os" ]; then case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) os=windows ;; *) os=unix ;; esac; fi
schtasks="${OPTIVEM_SCHTASKS:-schtasks.exe}"
crontab_cmd="${OPTIVEM_CRONTAB:-crontab}"
bin="${OPTIVEM_LOOP_BIN:-$HOME/.local/bin}"
loops=(triage refine implement)

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in install|list|remove) ;; *) usage ;; esac
dir=. print=false
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --print) print=true; shift ;;
    *) usage ;;
  esac
done

winpath() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }
if [ "$cmd" != list ]; then
  clone="$(cd "$dir" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null | tr -d '\r')" || clone=""
  [ -n "$clone" ] || fail "$dir is not a git clone"
  [ "$os" = windows ] && clone="$(winpath "$clone")"
  name="$(basename "$clone")"
fi

# Minutes for a loop: the setting, else (only when the key is absent or empty) the default. A settings file that
# cannot be read is an error, never the default. The value must be a schedule: a number of minutes that divides 60
# (below 60), a multiple of 60 up to 23 hours, or a multiple of 1440.
minutes() {
  local v d err
  case "$1" in triage) d=1440 ;; refine) d=60 ;; implement) d=15 ;; esac
  err="$(mktemp)"
  if ! v="$(bash "$here/config.sh" --get "loopMinutes.$1" "$clone" 2>"$err")"; then
    v="$(tr -d '\r' <"$err" | grep -v '^$' | tail -n 1)"; rm -f "$err"
    fail "could not read loopMinutes.$1 from the settings: ${v:-config.sh failed}"
  fi
  rm -f "$err"; v="$(tr -d '\r' <<<"$v")"
  [ -n "$v" ] || v="$d"
  [[ "$v" =~ ^[1-9][0-9]*$ ]] || fail "loopMinutes.$1 is \"$v\": set a whole number of minutes (e.g. $d)"
  if ! { [ "$v" -lt 60 ] && [ $((60 % v)) -eq 0 ]; } && ! { [ $((v % 60)) -eq 0 ] && [ "$v" -le 1380 ]; } \
     && [ $((v % 1440)) -ne 0 ]; then
    fail "loopMinutes.$1 is $v, not a schedule: use a number of minutes that divides 60 (below 60), a multiple of 60 up to 23 hours (1380), or a multiple of 1440 (days)"
  fi
  echo "$v"
}

# The user's crontab; "no crontab for <user>" is an empty one, any other failure stops with its cause.
crontab_read() {
  local out err rc
  err="$(mktemp)"
  out="$("$crontab_cmd" -l 2>"$err")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    if grep -qi 'no crontab for' "$err"; then rm -f "$err"; return 0; fi
    out="$(tr -d '\r' <"$err" | grep -v '^$' | tail -n 1)"; rm -f "$err"
    fail "crontab -l failed (exit $rc): ${out:-no message}"
  fi
  rm -f "$err"; printf '%s' "$out"
}

# Every Task Scheduler task as CSV; a failing query stops with its cause (never read as "no tasks").
sch_tasks() {
  local out err rc
  err="$(mktemp)"
  out="$(sch /Query /FO CSV /NH 2>"$err")"; rc=$?
  if [ "$rc" -ne 0 ]; then
    out="$(tr -d '\r' <"$err" | grep -v '^$' | tail -n 1)"; rm -f "$err"
    fail "schtasks /Query failed (exit $rc): ${out:-no message}"
  fi
  rm -f "$err"; tr -d '\r' <<<"$out"
}
cron_when() {
  local m="$1"
  if [ $((m % 1440)) -eq 0 ]; then [ "$m" -eq 1440 ] && echo "0 6 * * *" || echo "0 6 */$((m / 1440)) * *"
  elif [ $((m % 60)) -eq 0 ]; then [ "$m" -eq 60 ] && echo "0 * * * *" || echo "0 */$((m / 60)) * * *"
  else echo "*/$m * * * *"; fi
}
sch_when() {
  local m="$1"
  if [ $((m % 1440)) -eq 0 ]; then echo "/SC DAILY /MO $((m / 1440)) /ST 06:00"
  elif [ $((m % 60)) -eq 0 ]; then echo "/SC HOURLY /MO $((m / 60))"
  else echo "/SC MINUTE /MO $m"; fi
}
sq() { printf "'%s'" "${1//\'/\'\\\'\'}"; }   # single-quote for a shell command line

# schtasks from Git Bash: no MSYS path conversion of /Create, /TN and the like.
sch() { MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$schtasks" "$@"; }

ensure_launcher() {
  $print && return 0
  bash "$here/loop.sh" --install "$bin" >/dev/null || fail "could not install the optivem-loop launcher in $bin"
}

case "$os:$cmd" in
  windows:install)
    bash_exe="${OPTIVEM_BASH_EXE:-$(cygpath -w "$(command -v bash)" 2>/dev/null)}"
    [ -n "$bash_exe" ] || fail "could not find bash.exe (run this from Git Bash)"
    launcher="$(winpath "$bin/optivem-loop")"
    # Check every loop's interval and command before the first /Create, so a bad setting never leaves a partial install.
    declare -A mins trs
    for l in "${loops[@]}"; do
      mins[$l]="$(minutes "$l")" || exit 1
      trs[$l]="conhost.exe --headless \"$bash_exe\" -lc \"$(sq "$launcher") $l -C $(sq "$clone")\""
      [ "${#trs[$l]}" -le 261 ] || fail "the task command for $l is ${#trs[$l]} characters, over the 261 Task Scheduler allows: move the clone to a shorter path"
    done
    ensure_launcher
    for l in "${loops[@]}"; do
      m="${mins[$l]}"; tr="${trs[$l]}"
      tn="optivem\\$l-$name"
      # shellcheck disable=SC2046
      if $print; then
        printf 'schtasks /Create /F /TN "%s" %s /TR %s\n' "$tn" "$(sch_when "$m")" "$tr"
      else
        sch /Create /F /TN "$tn" $(sch_when "$m") /TR "$tr" >/dev/null || fail "schtasks could not create $tn"
        echo "optivem: registered $tn ($(sch_when "$m"))"
      fi
    done ;;
  windows:remove)
    $print || { tasks="$(sch_tasks)" || exit 1; }
    for l in "${loops[@]}"; do
      tn="optivem\\$l-$name"
      if $print; then printf 'schtasks /Delete /F /TN "%s"\n' "$tn"; continue; fi
      rc=0; grep -qF "$(tr '[:upper:]' '[:lower:]' <<<"\"\\$tn\",")" <<<"$(tr '[:upper:]' '[:lower:]' <<<"$tasks")" || rc=$?  # never mix the grep case and fixed-string flags: GNU grep 3.0 aborts (optivem/claude-skills#840)
      [ "$rc" -le 1 ] || fail "grep failed (exit $rc) while looking for $tn"
      if [ "$rc" -eq 0 ]; then
        sch /Delete /F /TN "$tn" >/dev/null || fail "schtasks could not delete $tn"
        echo "optivem: removed $tn"
      else
        echo "optivem: $tn is not registered"
      fi
    done ;;
  windows:list)
    out="$(sch_tasks)" || exit 1
    jobs="$(grep -i '^"\\optivem\\' <<<"$out" | awk -F'","' '!seen[$1]++ { sub(/^"/, "", $1); print $1 "  next run: " $2 }')"
    if [ -n "$jobs" ]; then echo "$jobs"; else echo "optivem: no loop jobs are registered"; fi ;;
  unix:install|unix:remove)
    launcher="$bin/optivem-loop"
    current="$(crontab_read)" || exit 1
    keep="$(grep -vF " # optivem-loop " <<<"$current" | grep -v '^$')"
    others="$(grep -F " # optivem-loop " <<<"$current" | grep -vE " # optivem-loop (triage|refine|implement) $(printf '%s' "${clone//%/\\%}" | sed 's/[][\.*^$+?(){}|]/\\&/g')\$")"
    new="$keep"; [ -n "$others" ] && new="${new:+$new$'\n'}$others"
    if [ "$cmd" = install ]; then
      ensure_launcher
      for l in "${loops[@]}"; do
        m="$(minutes "$l")" || exit 1
        line="$(cron_when "$m") PATH=$(sq "$PATH") $(sq "$launcher") $l -C $(sq "$clone") >>\"\$HOME/.claude/optivem-runs/cron.log\" 2>&1 # optivem-loop $l $clone"
        line="${line//%/\\%}"   # cron reads a bare % as a newline
        new="${new:+$new$'\n'}$line"
      done
      $print || mkdir -p "$HOME/.claude/optivem-runs"
    fi
    if $print; then printf '%s\n' "$new"; exit 0; fi
    if [ -z "$new" ]; then
      [ -z "$current" ] || "$crontab_cmd" -r || fail "crontab -r could not remove the crontab"
    else printf '%s\n' "$new" | "$crontab_cmd" - || fail "crontab could not be written"; fi
    if [ "$cmd" = install ]; then echo "optivem: installed the triage, refine and implement jobs for $clone (crontab -l)"
    else echo "optivem: removed the loop jobs of $clone"; fi ;;
  unix:list)
    current="$(crontab_read)" || exit 1
    jobs="$(grep -F " # optivem-loop " <<<"$current")"
    if [ -n "$jobs" ]; then echo "$jobs"; else echo "optivem: no loop jobs are installed"; fi ;;
esac
exit 0
