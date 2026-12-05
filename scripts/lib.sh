# Shared helpers for the scripts in this folder; source it, don't run it:
#   . "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
# Set blocked_msg before calling ghs to say what is skipped when the session blocks GraphQL.

# A failure that already exited 5 (session block) keeps its code and message.
die() { local rc=$?; [ "$rc" -ne 5 ] || exit 5; echo "optivem: $*" >&2; exit 1; }
# jq on Windows ends lines with CRLF; strip the CR so values compare cleanly.
jqr() { jq -r "$@" | tr -d '\r'; }

errf="$(mktemp)"; trap 'rm -f "$errf"' EXIT
blocked='GraphQL is not available|sessions are bound to their configured repositories'
[ -n "${blocked_msg:-}" ] \
  || blocked_msg="this step can't run from this session (GitHub GraphQL is blocked, e.g. a cloud/phone session); skipping it"
# gh, but a session that blocks GraphQL or REST paths outside its repos exits 5 with one line.
ghs() {
  local out rc=0
  out="$(gh "$@" 2>"$errf")" || rc=$?
  if [ "$rc" -ne 0 ]; then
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
# owner/repo of a clone (default: the current directory), from its origin remote (gh repo view only when that
# isn't a GitHub URL).
repo_of() {
  local dir="${1:-.}" slug
  slug="$(git -C "$dir" remote get-url origin 2>/dev/null | tr -d '\r' \
    | sed -nE 's#^(https://([^@/]+@)?github\.com/|git@github\.com:|ssh://git@github\.com(:22)?/)([^/]+/[^/]+)/?$#\4#p')" || slug=""
  slug="${slug%.git}"
  if [ -n "$slug" ]; then echo "$slug"; else (cd "$dir" && gh repo view --json nameWithOwner -q .nameWithOwner | tr -d '\r'); fi
}
