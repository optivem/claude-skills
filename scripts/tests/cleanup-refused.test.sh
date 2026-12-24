#!/usr/bin/env bash
# Regression test (optivem/claude-skills#754): a test's cleanup `rm -rf` of its temp dir that a guard refuses (here: a
# stub rm that waits on stdin, then refuses) must not hang. cloud-setup.test.sh runs with a stdin that never ends; it
# has to finish by itself and name the path it could not remove. The limit is far above the target's own time (20 to 30 s
# on a busy computer) and below the stdin's, so only a real wait on stdin reaches it. CLEANUP_TARGET names another test file to check.
# Run: bash scripts/tests/cleanup-refused.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
target="${CLEANUP_TARGET:-$scripts/tests/cloud-setup.test.sh}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" </dev/null 2>/dev/null' EXIT
mkdir -p "$tmp/fake" "$tmp/base"
# rm stub: refuses (after waiting for a line on stdin, as a prompting guard does) the test's own temp dir under the base dir.
cat > "$tmp/fake/rm" <<SH
#!/bin/sh
real="$(command -v rm)"
for a in "\$@"; do
  case "\$a" in -*) continue ;; esac
  if [ "\$(dirname "\$a")" = "$tmp/base" ] && [ -d "\$a/stub" ]; then read -r _; echo "rm: refused \$a" >&2; exit 1; fi
done
exec "\$real" "\$@"
SH
chmod +x "$tmp/fake/rm"
pass=0; fail=0
check() { if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; printf '%s\n' "$out" | sed 's/^/  | /'; fi; }

s=$SECONDS
out="$(PATH="$tmp/fake:$PATH" TMPDIR="$tmp/base" timeout 90 bash "$target" < <(exec sleep 180 2>/dev/null) 2>&1)"; rc=$?
took=$((SECONDS - s))
check "finishes without waiting on the refused rm" '[ "$took" -lt 90 ]'
check "names the path it could not remove" 'grep -q "could not remove $tmp/base/" <<<"$out"'
echo "cleanup-refused.test.sh: $pass passed, $fail failed"
[ "$fail" = 0 ]
