#!/usr/bin/env bash
# Warns when Git for Windows is older than a minimum version (optivem/claude-skills#590). Prints nothing on other
# OSes and when Git is current. Never runs the installer: its steps need every Git Bash process closed first.
# Usage: git-version-check.sh [--min <major.minor>] [--os <uname -s>] [--git-version "<git --version output>"]
min=2.56 os="$(uname -s)" gv=""
while [ $# -gt 0 ]; do
  case "$1" in
    --min) min="${2:-}"; shift 2 ;;
    --os) os="${2:-}"; shift 2 ;;
    --git-version) gv="${2:-}"; shift 2 ;;
    *) echo "usage: git-version-check.sh [--min <major.minor>] [--os <name>] [--git-version <text>]" >&2; exit 2 ;;
  esac
done
case "$os" in MINGW*|MSYS*|CYGWIN*|Windows*) ;; *) exit 0 ;; esac
[ -n "$gv" ] || gv="$(git --version 2>/dev/null)"
v="$(printf '%s' "$gv" | grep -Eo '[0-9]+\.[0-9]+' | head -1)"
[ -n "$v" ] || exit 0
older="$(printf '%s\n%s\n' "$v" "$min" | sort -t. -k1,1n -k2,2n | head -1)"
if [ "$v" != "$min" ] && [ "$older" = "$v" ]; then
  cat <<EOF
warning: Git for Windows $v is older than $min. Its msys runtime can crash on Windows 11 and leave *.stackdump files in your clones.
To update (this cannot run from inside a Claude Code session: the installer aborts while any bash process is open):
  1. Close every Claude Code session, VS Code and Git Bash window.
  2. In PowerShell, run: winget upgrade --id Git.Git
EOF
fi
exit 0
