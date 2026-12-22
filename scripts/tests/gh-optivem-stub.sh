#!/usr/bin/env bash
# A `gh` stand-in with the gh-optivem calls the plugin makes, sourced by tests, not run: gh_optivem_stub <bin dir> writes
# it there (put the dir on PATH). `optivem --version` prints STUB_GHO_VERSION (default v1.15.2; `none`: not installed,
# as gh reports it). `optivem sync` appends the directory it runs in to $STUB_GHO_LOG and prints what gh-optivem prints:
# held for a clone with a push hold, else STUB_SYNC_LINE with exit STUB_SYNC_RC when that is set, else it pulls (rebase) and pushes.
# `optivem commit` only logs OPTIVEM_OWNER and its arguments there, one per line.
# `optivem tickets` logs its arguments there on one line, prints STUB_TICKETS_OUT, and STUB_TICKETS_ERR on stderr, and exits STUB_TICKETS_RC (0).
gh_optivem_stub() {
  mkdir -p "$1"
  cat > "$1/gh" <<'STUB'
#!/usr/bin/env bash
[ "${1:-}" = optivem ] || exit 1
if [ "${STUB_GHO_VERSION:-}" = none ]; then echo 'unknown command "optivem" for "gh"' >&2; exit 1; fi
case "${2:-}" in
  --version) echo "gh-optivem ${STUB_GHO_VERSION:-v1.15.2}"; echo "template:  v1.0.0 (abc)" ;;
  sync)
    pwd >> "${STUB_GHO_LOG:-/dev/null}"
    printf -- '============================================\n  Mode: single repo (x)\n============================================\n\n--- . ---\n  trunk-based (on `main`)\n'
    f="$(git rev-parse --git-common-dir)/optivem-push-hold"
    if [ -f "$f" ]; then echo "  ⏭ not pulled or pushed: pull held by $(head -n1 "$f")"
    elif [ -n "${STUB_SYNC_RC:-}" ]; then echo "  ⚠ ${STUB_SYNC_LINE:-Not synced — stub}"; echo "ERROR: 1 failed" >&2; exit "$STUB_SYNC_RC"
    else git pull -q --rebase >&2 && git push -q >&2 && echo "  ✓ pushed (trunk-based)"; fi
    echo "  Done. 1 synced, 0 skipped, 0 conflict(s), 0 refused, 0 failed." ;;
  commit) shift 2; printf '%s\n' "owner=${OPTIVEM_OWNER:-}" "$@" >> "${STUB_GHO_LOG:-/dev/null}" ;;
  tickets) shift 2; echo "tickets $*" >> "${STUB_GHO_LOG:-/dev/null}"; sleep "${STUB_TICKETS_SLEEP:-0}"
    [ -z "${STUB_TICKETS_OUT:-}" ] || printf '%s\n' "$STUB_TICKETS_OUT"
    [ -z "${STUB_TICKETS_ERR:-}" ] || printf '%s\n' "$STUB_TICKETS_ERR" >&2
    exit "${STUB_TICKETS_RC:-0}" ;;
  *) exit 1 ;;
esac
STUB
  chmod +x "$1/gh"
}
