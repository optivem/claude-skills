#!/usr/bin/env bash
# Shared harness for the preflight tests (preflight.test.sh, preflight-workflows, -cloud, -rules and -repo), sourced, not
# run: a plugin copy in a temp dir, `gh`, `claude` and `curl` stubbed on PATH (no network), a git repo for a/b, and
# `run` (preflight.sh on it, into $out and $plugin_line). Split in five files so run.sh runs them side by side
# (optivem/claude-skills#349: one file took minutes on Windows Git Bash, where each preflight.sh run costs seconds).
# Each file starts with the trivial stand-ins (`fast`) and puts back (`real`) only the scripts its sections test.
set -uo pipefail
src="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

export HOME="$tmp/home"; mkdir -p "$HOME/.claude/plugins" "$tmp/bin"
unset CLAUDE_CONFIG_DIR CLAUDE_CODE_REMOTE
export TMPDIR="$tmp" STUB_DIR="$tmp"
# The plugin copy under test (not under plugins/cache, so its installed version comes from installed_plugins.json).
plugin="$tmp/plugin"; mkdir -p "$plugin/.claude-plugin"
mkdir -p "$plugin/scripts"; cp "$src"/scripts/*.sh "$plugin/scripts/"; cp -r "$src/scripts/migrations" "$plugin/scripts/"; cp -r "$src/config" "$plugin/"  # not scripts/tests: copying it took ~20 s on Windows
printf '{"version":"9.9.9","repository":"https://github.com/o/r"}\n' > "$plugin/.claude-plugin/plugin.json"
# Speed (optivem/claude-skills#349): on Windows Git Bash each preflight.sh run costs seconds, mostly in spawning the
# helper scripts (deny-rules.sh, version.sh, migrate.sh, repo-rules.sh, ruleset.sh, pipeline-bug-workflow.sh, gh-optivem.sh).
# Sections that do not test them run with trivial stand-ins (fast); the sections that do test them put the real
# scripts back (real <name>...).
stand_ins="deny-rules version migrate repo-rules ruleset pipeline-bug-workflow gh-optivem"
realdir="$tmp/real"; mkdir -p "$realdir"
for s in $stand_ins; do cp "$plugin/scripts/$s.sh" "$realdir/$s.sh"; done
real() { local s; for s in "$@"; do cp "$realdir/$s.sh" "$plugin/scripts/$s.sh"; done; }
fast() { local s; for s in "$@"; do
  case "$s" in
    deny-rules) printf '#!/usr/bin/env bash
exit 0
' ;;
    version) printf '#!/usr/bin/env bash
echo status=unknown
' ;;
    migrate|repo-rules) printf '#!/usr/bin/env bash
exit 0
' ;;
    ruleset) printf '#!/usr/bin/env bash
echo "info ruleset: stand-in"
' ;;
    gh-optivem) printf '#!/usr/bin/env bash
echo "gh-optivem 9.9.9 (stand-in)"
' ;;
    pipeline-bug-workflow) printf '#!/usr/bin/env bash
echo none
' ;;
  esac > "$plugin/scripts/$s.sh"
done; }
installed() { printf '{"plugins":{"optivem@claude-skills":[{"version":"%s"}]}}\n' "$1" > "$HOME/.claude/plugins/installed_plugins.json"; }

cat > "$tmp/bin/curl" <<'SH'
#!/usr/bin/env bash
# Host probes (-sI): exit 56 (proxy refusal) for a host in STUB_BLOCKED, else reachable; logged apart from version fetches.
case " $* " in *" -sI "*)
  echo "${*: -1}" >> "$STUB_DIR/probe.log"
  for b in ${STUB_BLOCKED:-}; do [ "${*: -1}" = "https://$b" ] && exit 56; done
  exit 0 ;;
esac
echo "$*" >> "$STUB_DIR/curl.log"
[ -n "${STUB_LATEST:-}" ] || exit 7
echo "{\"version\":\"$STUB_LATEST\"}"
SH
printf '#!/usr/bin/env bash\nexit 1\n' > "$tmp/bin/gh"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$tmp/bin/claude"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH"

repo="$tmp/repo"; git init -q -b main "$repo"; git -C "$repo" remote add origin https://github.com/a/b.git
repo_m="$(git -C "$repo" rev-parse --show-toplevel)"  # the form git prints: C:/Users/... on Windows Git Bash where mktemp gave /tmp/...
run() { out="$(bash "$plugin/scripts/preflight.sh" "$repo" 2>&1)"; plugin_line="$(grep ' plugin:' <<<"$out" | head -n1)"; }
installed 2.1.0
# The gh stub for the repo checks: open PRs, remote branches and their compare counts, the user, the labels.
gh_repo_stub() {
cat > "$tmp/bin/gh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *graphql*) echo "GraphQL is not available in this session" >&2; exit 1 ;;
  *labels=deferred*) ;;  # migration 003: no deferred tickets
  # a ticket waiting for its reporter only when STUB_PENDING is set
  *labels=pending-verification*) [ -z "${STUB_PENDING:-}" ] || echo '{"number":4,"title":"fixed","who":["rep"]}' ;;
  *repos/a/b/issues/4/events*) echo 2026-01-01T00:00:00Z ;;
  *repos/a/b/issues/4/comments*) ;;
  "api user --jq .login") [ -n "${STUB_PENDING:-}" ] && echo t ;;
  *repos/a/b/pulls*) printf '%s
' ${STUB_PRS:-} ;;
  *repos/a/b/branches*) printf '%s
' main ${STUB_STRAY:-} ;;
  *repos/a/b/compare/main...merged-x*) echo 0 ;;
  *repos/a/b/compare/main...work/y*) echo 3 ;;
  *repos/a/b/compare/*) exit 1 ;;
  "api -i user"*) [ -n "${STUB_USER:-}" ] ;;
  *repos/a/b/actions/permissions*) [ -n "${STUB_NOPERM:-}" ] && exit 1; echo "{\"enabled\":${STUB_ACTIONS:-true}}" ;;
  *repos/a/b/labels/discussion*) [ -n "${STUB_OLD_DEC:-}" ] ;;
  *repos/a/b/labels/decision*) [ -z "${STUB_OLD_DEC:-}" ] ;;
  *repos/a/b/labels*) [ -n "${STUB_NO_STATUS_LABELS:-}" ] || printf '%s\n' "status: backlog" "status: ready" "status: in-progress" ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"
}
# The summary line and the exit code: finish <name>.
finish() { echo "$1: $pass passed, $fail failed"; [ "$fail" -eq 0 ]; }
