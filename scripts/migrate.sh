#!/usr/bin/env bash
# One-time migrations between plugin versions (optivem/claude-skills#258): /optivem:setup runs it (optivem/claude-skills#673).
# Usage: migrate.sh [list | show [<name>] | apply [<name>] | --hook] [-C <dir>] [--workspace] [--repo <x>]...
#   Scope: the current repo (-C <dir>, default .); --scope, --workspace or --repo <x>: as scope.sh resolves them.
#   list   (skips the check of a migration the repo already did: its name is in `.git/optivem-migrate-done`, written when a
#          check finds it done, optivem/claude-skills#734; `show` and `apply` always check the live state)
#          one line per repo and migration: `pending <owner/repo> <name>: <what is left>`, `done <owner/repo> <name>` or
#          `error <owner/repo> <name>: <message>`; last line `pending=<count>`.
#   show   for each pending migration (or only <name>): `== <owner/repo> <name>`, then what applying it would change.
#   apply  applies each pending migration (or only <name>), then checks the live state again: `applied <owner/repo> <name>`
#          or `failed <owner/repo> <name>: <what is still left>`; a migration that is not pending is a no-op.
#   --hook the SessionStart FYI (never applies anything): when the current repo has a pending migration, one hook JSON line
#          ("run /optivem:setup"); silent otherwise, outside a repo, or within a day of a check that found nothing
#          (stamp `.git/optivem-migrate.stamp`). Always exits 0.
# A migration is a script `scripts/migrations/<NNN>-<name>.sh` (run in name order; OPTIVEM_MIGRATIONS_DIR overrides the
# folder for tests), called as `bash <file> check|show|apply <owner/repo> <clone>` with OPTIVEM_USER_SETTINGS set to the
# user settings file. It finds what is pending from the live state (labels, settings keys), never a stored version, so it
# is idempotent and works the same on every computer. `check`: exit 0 pending (one line: what is left), 1 nothing left,
# 3 error. Its first `# Migration: <summary>` line describes it. A <name> argument matches `<NNN>-<name>` or `<name>`.
# Exit: 0 ok (list: also with pending migrations), 1 an apply left its migration pending, 2 usage, 3 a check or apply error.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$here/lib.sh"
usage() { echo "Usage: migrate.sh [list | show [<name>] | apply [<name>] | --hook] [-C <dir>] [--workspace] [--repo <x>]..." >&2; exit 2; }

cmd=list name="" dir=. scope_args=()
case "${1:-}" in
  list|show|apply|--hook) cmd="$1"; shift ;;
esac
if [ "$cmd" = show ] || [ "$cmd" = apply ]; then
  case "${1:-}" in ''|-*) ;; *) name="$1"; shift ;; esac
fi
while [ $# -gt 0 ]; do
  case "$1" in
    -C) [ -n "${2:-}" ] || usage; dir="$2"; shift 2 ;;
    --workspace) scope_args+=(--workspace); shift ;;
    --repo) [ -n "${2:-}" ] || usage; scope_args+=(--repo "$2"); shift 2 ;;
    *) usage ;;
  esac
done

mdir="${OPTIVEM_MIGRATIONS_DIR:-$here/migrations}"
export OPTIVEM_USER_SETTINGS="${OPTIVEM_USER_SETTINGS:-$HOME/.claude/optivem.json}"
migrations=()
if [ -d "$mdir" ]; then
  for f in "$mdir"/[0-9]*.sh; do [ -f "$f" ] && migrations+=("$f"); done
fi
if [ -n "$name" ]; then
  keep=()
  for f in "${migrations[@]}"; do
    b="$(basename "$f" .sh)"
    { [ "$b" = "$name" ] || [ "${b#*-}" = "$name" ]; } && keep+=("$f")
  done
  [ "${#keep[@]}" -gt 0 ] || { echo "optivem: no migration named '$name' (migrate.sh list shows them)" >&2; exit 2; }
  migrations=("${keep[@]}")
fi

# The repos in scope: `<owner/repo> <path>` lines.
repos() {
  if [ "${#scope_args[@]}" -gt 0 ]; then
    bash "$here/scope.sh" -C "$dir" "${scope_args[@]}" | tail -n +2
  else
    git -C "$dir" rev-parse --show-toplevel >/dev/null 2>&1 || { echo "optivem: $dir is not a git repo" >&2; return 1; }
    local top slug
    top="$(git -C "$dir" rev-parse --show-toplevel | tr -d '\r')"
    slug="$(repo_of "$top")" || { echo "optivem: can't tell the GitHub repo of $top" >&2; return 1; }
    echo "$slug $top"
  fi
}

# check <file> <slug> <path>: sets $state (pending|done|error) and $detail.
check() {
  local out rc=0
  out="$(bash "$1" check "$2" "$3" 2>&1)" || rc=$?
  out="$(tr -d '\r' <<<"$out" | grep . | head -n 1)"
  case "$rc" in
    0) state=pending; detail="${out:-pending}" ;;
    1) state=done; detail="" ;;
    *) state=error; detail="${out:-check failed (exit $rc)}" ;;
  esac
}

if [ "$cmd" = --hook ]; then
  export OPTIVEM_GH_WAIT=0   # a hook: a limited call fails at once and is said, never waited out (#1106)
  git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || exit 0
  [ "${#migrations[@]}" -gt 0 ] || exit 0
  stamp="$(git -C "$dir" rev-parse --absolute-git-dir 2>/dev/null | tr -d '\r')/optivem-migrate.stamp"
  if [ -f "$stamp" ] && [ $(( $(date +%s) - $(cat "$stamp" 2>/dev/null || echo 0) )) -lt 86400 ]; then exit 0; fi
  list="$(repos 2>/dev/null)" || exit 0
  read -r slug path <<<"$list"
  [ -n "${slug:-}" ] || exit 0
  names=() errors=0 limited=""
  for f in "${migrations[@]}"; do
    check "$f" "$slug" "$path"
    case "$state" in pending) names+=("$(basename "$f" .sh)") ;; error) errors=1; [[ "$detail" != *"ate limit"* ]] || limited="$detail" ;; esac
  done
  if [ "${#names[@]}" -gt 0 ]; then
    msg="optivem: ${#names[@]} migration(s) pending for $slug ($(IFS=,; echo "${names[*]}" | sed 's/,/, /g')): run /optivem:setup to see and apply them."
    jq -cn --arg m "$msg" '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $m}}'
  elif [ -n "$limited" ]; then
    jq -cn --arg m "optivem: could not check for pending migrations of $slug: $limited" '{systemMessage: $m}'
  elif [ "$errors" -eq 0 ]; then
    date +%s > "$stamp" 2>/dev/null
  fi
  exit 0
fi

list="$(repos)" || exit 3
pending=0 rc=0
while read -r slug path; do
  [ -n "${slug:-}" ] || continue
  donefile="$(git -C "$path" rev-parse --absolute-git-dir 2>/dev/null | tr -d '\r')/optivem-migrate-done"
  for f in "${migrations[@]}"; do
    m="$(basename "$f" .sh)"
    if [ "$cmd" = list ] && [ -f "$donefile" ] && grep -qxF -- "$m" "$donefile" 2>/dev/null; then
      echo "done $slug $m"; continue
    fi
    check "$f" "$slug" "$path"
    if [ "$state" = done ] && [ "$donefile" != /optivem-migrate-done ]; then
      grep -qxF -- "$m" "$donefile" 2>/dev/null || echo "$m" >> "$donefile" 2>/dev/null
    fi
    case "$cmd:$state" in
      list:pending) echo "pending $slug $m: $detail"; pending=$((pending + 1)) ;;
      list:done) echo "done $slug $m" ;;
      *:error) echo "error $slug $m: $detail"; rc=3 ;;
      show:pending)
        echo "== $slug $m"
        out="$(bash "$f" show "$slug" "$path" 2>&1)" || { echo "error $slug $m: $(tr -d '\r' <<<"$out" | tail -n 1)"; rc=3; continue; }
        tr -d '\r' <<<"$out"; pending=$((pending + 1)) ;;
      apply:pending)
        pending=$((pending + 1))
        out="$(bash "$f" apply "$slug" "$path" 2>&1)" || { echo "error $slug $m: $(tr -d '\r' <<<"$out" | tail -n 1)"; rc=3; continue; }
        [ -z "$out" ] || tr -d '\r' <<<"$out" | sed 's/^/  /'
        check "$f" "$slug" "$path"
        case "$state" in
          done) echo "applied $slug $m" ;;
          pending) echo "failed $slug $m: $detail"; [ "$rc" -ne 0 ] || rc=1 ;;
          *) echo "error $slug $m: $detail"; rc=3 ;;
        esac ;;
    esac
  done
done <<<"$list"
[ "$cmd" != list ] || echo "pending=$pending"
[ "$cmd" = list ] || [ "$pending" -gt 0 ] || [ "$rc" -ne 0 ] || echo "nothing to migrate"
exit "$rc"
