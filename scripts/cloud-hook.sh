#!/usr/bin/env bash
# Deprecated name of self-update-hook.sh (optivem/claude-skills#174): kept for one release because cloud environments'
# cached setup scripts still call it. Forwards every argument. Remove after the next release.
exec bash "$(dirname "${BASH_SOURCE[0]}")/self-update-hook.sh" "$@"
