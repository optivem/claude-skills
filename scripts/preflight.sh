#!/usr/bin/env bash
# Environment pre-flight for an unattended run (/optivem:implement): finds what would stop the run after the user has left.
# Read-only. Prints one line per finding: `ok <check>: ...`, `info <check>: ...` (handled by the run, or not fixable
# from this session: report it once, ask nothing), `warn <check>: ...` (the run continues without it, and the user can
# fix it now: ask) or `fail <check>: ...` (the run can't work).
#
# Usage: preflight.sh [--workspace | --scope] [clone-dir...] | preflight.sh --needs|--allow-rules|--rule-files [clone-dir...] | preflight.sh --drift [--scope] [clone-dir...]
#   clone-dir    the repos to check (default: the current directory's repo)
#   --workspace  check every repo in `workspace.sh --code-workspace`, and list folders named there with no clone
#   --scope      the same for the repos of `workspace.sh --scope` (the default scope: the repos file), in its order
#   --needs      only print what a cloud environment needs for these repos (/optivem:setup), from the same detection, one per line:
#                `toolchain <name> installed|missing <install line, or - for docker>`, `host <host> reachable|blocked
#                toolchain:<name>|image:<image,...>` (each needed toolchain's download hosts, each image registry), `skip <image>`
#                (an image named through a variable); exit 0
#   --allow-rules  only print the allow rules these repos' commits, syncs and closes need that no settings file has yet, one
#                per line (the plugin's sync and close scripts, `gh optivem commit` and `gh optivem sync`, plus `Bash(<command>*)` for a custom commitCommand or
#                syncCommand), for /optivem:setup to write into ~/.claude/settings.json; nothing printed: all there; exit 0
#   --rule-files only print the size of the always-loaded rule files (optivem/claude-skills#1047), for /optivem:setup: one line for
#                the user's CLAUDE.md and one per CLAUDE.md and .claude/CLAUDE.md of each repo, each with its @imports counted in
#                (4 levels, tokens = characters / 4); above ruleFileTokens (null: never) also one advice line; changes nothing;
#                exit 1: settings or a rule file can't be read
#   --drift      read-only setup drift check after a plugin update (optivem/claude-skills#582): one `drift <kind> <repo>: <what>` line per
#                step the repos still need (`allow-rules`, `label-rename` parked -> deferred, `pipeline-bug` stale, `sonar-caller` missing or stale), nothing printed when
#                none is needed; writes nothing; exit 0
#   --write-allow-rules <settings.json>  merge the rules read from stdin (one per line, e.g. --allow-rules' output) into
#                permissions.allow of that file (created when missing; de-duplicated; every other key kept; written through a
#                temp file); exit 1: the file is not valid JSON (left as it is)
#
# Checks (the plugin line first): settings files (`config.sh --validate` on ~/.claude/optivem.json and each <repo>/.claude/optivem.json),
# gh login and token scopes (REST), push access per repo, native statuses (`statuses` line: a `warn` while a
# /optivem:setup migration is pending, optivem/claude-skills#259; no GitHub project, optivem/claude-skills#281),
# the commit/sync/close allow rules and one per custom commitCommand/syncCommand (~/.claude/settings.json or
# <repo>/.claude/settings*.json; missing: `info`, never asked, since /optivem:setup writes them once per computer,
# optivem/claude-skills#200, #234), the `deferred` label per repo, the branch ruleset of a public trunk-based repo (`ruleset.sh --check`:
# `warn ruleset` when missing, `info` for a private repo, optivem/claude-skills#357),
# a leftover .github/workflows/implement.yml or implement-issues.yml (no CI implement workflow, optivem/claude-skills#781),
# the pipeline-Bug caller (`pipeline-bug-workflow.sh --check`: `warn pipeline-bug` when missing or stale, optivem/claude-skills#527),
# for a repo with `sonar.enabled`, the sonar-findings caller (`sonar-findings-workflow.sh --check`: `warn sonar-caller` when missing or stale, optivem/claude-skills#619),
# in a cloud session (CLAUDE_CODE_REMOTE=true) the toolchains the repos' files ask for (dotnet, java, node, docker; a missing
# one: its download hosts are probed, all reachable: `info toolchain` with the install line the run runs itself, a blocked
# host: `warn toolchain` naming it, with a setup-script line; docker can't be installed there: `info`),
# an installed one older than the repo pins (global.json, .nvmrc/.node-version, engines.node, pom.xml/build.gradle): `warn toolchain`,
# the image registries the repos' compose files pull from (cloud, with docker: each host probed, for Docker Hub also its auth and
# blob hosts; blocked: `warn registry`),
# the checked-out branch (on a branch other than the default one in a trunk-based repo, e.g. a cloud session's own
# branch: one `warn branch` line with the fix, optivem/claude-skills#150), and each other branch on the remote in a
# trunk-based repo (one `warn stray-branch` line per branch, except branches of open PRs, which fold into one info line: 0 commits ahead = delete command as the fix, else unique work, optivem/claude-skills#278),
# commits the clone holds that are ahead of its upstream (one `warn unpushed` line naming the count and the oldest
# commit: the run's first push would send them too, optivem/claude-skills#351),
# a push hold (sync.sh --hold) that no live run owns (no fresh owner marker of the same run: `warn push-hold` with the
# sync.sh --release fix; a live run's hold: `info`, optivem/claude-skills#606),
# jq older than 1.7 or unable to parse a date (`warn jq` with the upgrade command, optivem/claude-skills#612),
# the commands the repo's gate source names (`repo-rules.sh --check-gate`: a missing script or tool is `warn gate`, optivem/claude-skills#516),
# that gh-optivem is installed and new enough (`gh-optivem.sh check`: missing or older is a `fail` naming the upgrade command,
# optivem/claude-skills#896, #897),
# that a custom commitCommand lists --no-push and --files-only in its `--help` (`warn commitCommand`, optivem/claude-skills#573),
# where the run's tracking issue goes (`homeRepo`; null: the repo, or with several the first by `repoPriority` (with --scope the first of the repos file),
# else alphabetical; "none": off) and that it takes issues, missing clones, and whether the
# installed plugin is older than the version on main (`version.sh --check --status`: the same cached answer as the
# skills' Version first step, so the two never disagree and a run makes no second fetch, optivem/claude-skills#133),
# and once per computer the download-and-run deny list (config/deny-rules.json, read by deny-rules.sh; missing rules: `info`
# with the fix /optivem:setup, optivem/claude-skills#279).
#
# Exit codes: 0 no `fail` line, 1 at least one `fail` line (invalid settings, gh not logged in, no repo access),
# 2 bad arguments.
# The repos are checked side by side (up to 7 at once), each capped at OPTIVEM_PREFLIGHT_TIMEOUT seconds (default 300),
# not counting the time spent waiting for GitHub's rate limits.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPTIVEM_GH_LIB_ONLY=1 . "$here/lib.sh"
# Effective settings, read once per clone (optivem/claude-skills#349): one config.sh and one jq per clone instead of one
# config.sh spawn per key, which cost ~0.3 s each on Windows Git Bash. `cfg <var> <key> <dir>` sets <var> to the value
# (empty for null or missing; objects and arrays as compact JSON), as `config.sh --get` prints it.
declare -A CFG=() CFG_LOADED=()
cfg() {
  local d="$3" kk vv
  if [ -z "${CFG_LOADED[$d]:-}" ]; then
    CFG_LOADED[$d]=1
    while IFS=$'\t' read -r kk vv; do CFG["$d|$kk"]="$vv"; done < <(bash "$here/config.sh" "$d" 2>/dev/null \
      | jq -r 'to_entries[] | select(.value != null) | "\(.key)\t\(.value | if type == "object" or type == "array" then tojson else tostring end)"' 2>/dev/null | tr -d '\r')
  fi
  printf -v "$1" '%s' "${CFG[$d|$2]:-}"
}

usage() { sed -n '7,23p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }

ws=false scope=false needs_mode=false rules_mode=false files_mode=false drift_mode=false write_allow="" dirs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --workspace) ws=true; shift ;;
    --scope) ws=true; scope=true; shift ;;
    --needs) needs_mode=true; shift ;;
    --allow-rules) rules_mode=true; shift ;;
    --rule-files) files_mode=true; shift ;;
    --drift) drift_mode=true; shift ;;
    --write-allow-rules) [ $# -ge 2 ] || usage; write_allow="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) dirs+=("$1"); shift ;;
  esac
done

# --write-allow-rules (optivem/claude-skills#456): /optivem:setup's merge of the allow rules into a settings file.
if [ -n "$write_allow" ]; then
  { $ws || $needs_mode || $rules_mode || $files_mode || [ ${#dirs[@]} -gt 0 ]; } && usage
  f="$write_allow"; [ -L "$f" ] && f="$(readlink -f "$f")"
  mkdir -p "$(dirname "$f")"; [ -s "$f" ] || echo '{}' > "$f"
  jq -e . "$f" >/dev/null 2>&1 || { echo "optivem: $f is not valid JSON; left as it is" >&2; exit 1; }
  r="$(tr -d '\r' | sed '/^$/d' | jq -R . | jq -s .)" || exit 1
  tmp="$f.optivem.$$.tmp"
  if ! jq --argjson r "$r" '.permissions.allow = ((.permissions.allow // []) + $r | unique)' "$f" > "$tmp"; then
    rm -f "$tmp"; echo "optivem: couldn't add the allow rules to $f (unexpected shape); left as it is" >&2; exit 1
  fi
  mv "$tmp" "$f"; echo "optivem: $(jq length <<<"$r") allow rule(s) merged into $f"; exit 0
fi

failed=0
ok() { echo "ok $*"; }
warn() { echo "warn $*"; }
info() { echo "info $*"; }
fail() { echo "fail $*"; failed=1; }

slug_of() { # <clone top>: owner/repo of its github origin, or empty
  local url; url="$(git -C "$1" remote get-url origin 2>/dev/null || true)"
  sed -nE 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([^/]+/[^/]+)$#\2#p' <<<"${url%.git}"
}

pins=()  # toolchain versions the repos pin (cloud only, optivem/claude-skills#201)
needs=() # "<tool> <repo name>" per toolchain the repo's files ask for (cloud sessions only, optivem/claude-skills#185)
images=() # "<image>\t<repo name>" per image: line in the repo's compose files (cloud sessions only, optivem/claude-skills#213)
image_refs() { # <compose file>: the image of each `image:` line (no YAML parser), quotes and trailing comments dropped.
  # A service that also has `build:` is built locally and its `image:` only names the local tag: skipped, nothing is
  # pulled for it (optivem/claude-skills#224). A service is a key one level under `services:` (or, with no `services:`
  # key, a top-level key, the old compose format); `image:`/`build:` lines deeper in it belong to it.
  tr -d '\r' <"$1" | awk '
    function flush() { if (img != "" && !build) print img; img = ""; build = 0 }
    /^[[:space:]]*(#.*)?$/ { next }
    { match($0, /^[ ]*/); ind = RLENGTH }
    ind == 0 { flush(); insvc = ($0 ~ /^services:/); sind = insvc ? -1 : 0; next }
    insvc && sind < 0 { sind = ind }
    ind <= sind { flush(); next }
    /^[[:space:]]*(-[[:space:]]*)?build:/ { build = 1 }
    /^[[:space:]]*(-[[:space:]]*)?image:/ { v = $0; sub(/^[[:space:]]*(-[[:space:]]*)?image:[[:space:]]*/, "", v); img = v }
    END { flush() }' \
    | sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//; s/^["'"'"']//; s/["'"'"']$//'
}
registry_of() { # <image>: its registry host; no host part (first path segment without '.' or ':', not localhost): Docker Hub
  local first="${1%%/*}"
  if [ "$first" != "$1" ] && { case "$first" in *.*|*:*|localhost) true ;; *) false ;; esac; }; then echo "$first"
  else echo registry-1.docker.io; fi
}
hub_hosts="registry-1.docker.io auth.docker.io production.cloudflare.docker.com"
reg_hosts() { # <registry host>: every host a pull from it needs; Docker Hub also needs its auth and blob hosts (optivem/claude-skills#223)
  if [ "$1" = registry-1.docker.io ]; then echo "$hub_hosts"; else echo "$1"; fi
}
# Download hosts probe (optivem/claude-skills#212): one HTTPS HEAD request through the session's proxy, 3s, cached per host.
# OPTIVEM_PROBE_CURL overrides the curl command (tests). A blocked host (proxy refusal) or no network: not reachable.
probed=" "
probe() { # <host>: exit 0 when reachable
  case "$probed" in *" $1=ok "*) return 0 ;; *" $1=no "*) return 1 ;; esac
  if ${OPTIVEM_PROBE_CURL:-curl} -sI --max-time 3 -o /dev/null "https://$1" >/dev/null 2>&1; then probed="$probed$1=ok "; return 0; fi
  probed="$probed$1=no "; return 1
}
blocked_of() { # <host>...: the ones not reachable, comma-separated
  local h b=""; for h in "$@"; do probe "$h" || b="${b:+$b, }$h"; done; echo "$b"
}
tc_hosts() { # <tool>: the hosts its install line downloads from
  case "$1" in
    dotnet) echo "dot.net builds.dotnet.microsoft.com api.nuget.org" ;;
    java) echo "archive.ubuntu.com security.ubuntu.com repo.maven.apache.org" ;;
    node) echo "nodejs.org registry.npmjs.org" ;;
    go) echo "go.dev dl.google.com proxy.golang.org" ;;
    python) echo "archive.ubuntu.com security.ubuntu.com pypi.org files.pythonhosted.org" ;;
  esac
}
major_of() { grep -oE '[0-9]+' <<<"$1" | head -n1; }
pin_of() { # <tool>: "<kind>\t<spec>" of the pin its install line follows (the first exact pin, else the first minimum), or empty
  local p t r k v src best=""
  for p in "${pins[@]+"${pins[@]}"}"; do
    IFS=$'\t' read -r t r k v src <<<"$p"
    [ "$t" = "$1" ] || continue
    if [ "$k" = exact ]; then printf '%s\t%s\n' "$k" "$v"; return; fi
    [ -n "$best" ] || best="$k"$'\t'"$v"
  done
  [ -z "$best" ] || printf '%s\n' "$best"
}
tc_install() { # <tool>: the line that installs it (in the session, or in the cloud environment's setup script), at the
  # version the repos pin (optivem/claude-skills#221); a minimum the default already meets keeps the default
  local kind="" spec="" m n
  IFS=$'\t' read -r kind spec <<<"$(pin_of "$1")"
  m="$(major_of "$spec")"
  case "$1" in
    dotnet)
      if [[ "$spec" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]]; then n="--version $spec"
      elif [[ "$spec" =~ ^[0-9]+\.[0-9]+$ ]]; then n="--channel $spec"
      elif [[ "$spec" =~ ^[0-9]+$ ]]; then n="--channel $spec.0"
      else n="--channel LTS"; fi
      echo "curl -fsSL https://dot.net/v1/dotnet-install.sh | bash -s -- $n --install-dir /usr/local/dotnet && ln -sf /usr/local/dotnet/dotnet /usr/local/bin/dotnet" ;;
    java)
      n=21; [ -n "$m" ] && { [ "$kind" = exact ] || [ "$m" -gt 21 ]; } && n="$m"
      echo "apt-get update && apt-get install -y openjdk-$n-jdk-headless" ;;
    node)
      n="${spec#v}"
      if [[ "$n" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "curl -fsSL https://nodejs.org/dist/v$n/node-v$n-linux-x64.tar.xz | tar -xJ -C /usr/local --strip-components=1"
      elif [ -n "$m" ] && [[ "$spec" != lts* ]] && { [ "$kind" = exact ] || [ "$m" -gt 22 ]; }; then
        echo "v=\"\$(curl -fsSL https://nodejs.org/dist/index.json | jq -r '[.[] | select(.version | startswith(\"v$m.\"))][0].version')\" && curl -fsSL \"https://nodejs.org/dist/\$v/node-\$v-linux-x64.tar.xz\" | tar -xJ -C /usr/local --strip-components=1"
      else
        echo "curl -fsSL https://nodejs.org/dist/v22.11.0/node-v22.11.0-linux-x64.tar.xz | tar -xJ -C /usr/local --strip-components=1"
      fi ;;
    go) # the newest release of the pinned major.minor (or the newest release), from go.dev's release list (optivem/claude-skills#726)
      n="$(grep -oE '^[0-9]+\.[0-9]+(\.[0-9]+)?' <<<"$spec" | head -n1)"
      if [[ "$n" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "curl -fsSL https://go.dev/dl/go$n.linux-amd64.tar.gz | tar -xz -C /usr/local && ln -sf /usr/local/go/bin/go /usr/local/bin/go && ln -sf /usr/local/go/bin/gofmt /usr/local/bin/gofmt"
      else
        echo "v=\"\$(curl -fsSL 'https://go.dev/dl/?mode=json' | jq -r '[.[] | select(.version | startswith(\"go${n}\"))][0].version')\" && curl -fsSL \"https://go.dev/dl/\$v.linux-amd64.tar.gz\" | tar -xz -C /usr/local && ln -sf /usr/local/go/bin/go /usr/local/bin/go && ln -sf /usr/local/go/bin/gofmt /usr/local/bin/gofmt"
      fi ;;
    python) # the distribution's python3, or the pinned major.minor when apt has it
      n="$(grep -oE '[0-9]+\.[0-9]+' <<<"$spec" | head -n1)"
      if [ -n "$n" ]; then echo "apt-get update && apt-get install -y python$n python$n-venv python3-pip"
      else echo "apt-get update && apt-get install -y python3 python3-venv python3-pip"; fi ;;
  esac
}
have_bin() { # <tool>: exit 0 when installed (Python is python3; the cloud image keeps Go in /usr/local/go/bin)
  case "$1" in
    python) command -v python3 >/dev/null 2>&1 ;;
    go) command -v go >/dev/null 2>&1 || [ -x /usr/local/go/bin/go ] ;;
    *) command -v "$1" >/dev/null 2>&1 ;;
  esac
}
have_version() { # <tool>: the installed version, or empty
  case "$1" in
    dotnet) dotnet --version 2>/dev/null | head -n1 ;;
    node) node --version 2>/dev/null | head -n1 ;;
    java) local j; j="$(java -version 2>&1 | head -n1 | sed -E 's/^[^"]*"([^"]*)".*/\1/')"; echo "${j#1.}" ;;
    go) { go version 2>/dev/null || /usr/local/go/bin/go version 2>/dev/null; } | sed -nE 's/^go version go([0-9.]+).*/\1/p' ;;
    python) python3 --version 2>/dev/null | head -n1 | sed 's/^Python //' ;;
  esac
}
pin_ok() { # <tool> <kind> <spec> <installed version>: exit 1 when the installed one doesn't meet the pin (major; Python major.minor)
  local hm sm
  if [ "$1" = python ]; then
    hm="$(grep -oE '^[0-9]+\.[0-9]+' <<<"$4")"; sm="$(grep -oE '[0-9]+\.[0-9]+' <<<"$3" | head -n1)"
    [ -n "$hm" ] && [ -n "$sm" ] || return 0
    if [ "$2" = exact ]; then [ "$hm" = "$sm" ]; else [ "$(printf '%s\n%s\n' "$sm" "$hm" | sort -V | head -n1)" = "$sm" ]; fi; return
  fi
  if [ "$1" = go ]; then # go.mod's `go 1.22` is a minimum: major.minor at least
    hm="$(grep -oE '^[0-9]+\.[0-9]+' <<<"$4")"; sm="$(grep -oE '[0-9]+\.[0-9]+' <<<"$3" | head -n1)"
    [ -n "$hm" ] && [ -n "$sm" ] || return 0
    [ "$(printf '%s\n%s\n' "$sm" "$hm" | sort -V | head -n1)" = "$sm" ]; return
  fi
  hm="$(major_of "$4")"; sm="$(major_of "$3")"
  [ -n "$hm" ] && [ -n "$sm" ] || return 0
  if [ "$2" = exact ]; then [ "$hm" -eq "$sm" ]; else [ "$hm" -ge "$sm" ]; fi
}
detect() { # <clone top> <repo name>: adds to needs, pins and images what the repo's files ask for
  local top="$1" name="$2" files v f k composes c img
  files="$(git -C "$top" ls-files 2>/dev/null | sed 's#.*/##' | sort -u)"
  grep -qE '\.(csproj|sln)$' <<<"$files" && needs+=("dotnet $name")
  grep -qxE 'pom\.xml|build\.gradle(\.kts)?' <<<"$files" && needs+=("java $name")
  grep -qx 'package\.json' <<<"$files" && needs+=("node $name")
  grep -qx 'go\.mod' <<<"$files" && needs+=("go $name")
  grep -qxE '\.python-version|pyproject\.toml' <<<"$files" && needs+=("python $name")
  # Versions the repo pins (root files only; warn-only, optivem/claude-skills#201): "<tool>\t<repo>\t<kind>\t<spec>\t<source>"
  if [ -f "$top/global.json" ]; then
    v="$(jq -r '.sdk.version // empty' "$top/global.json" 2>/dev/null || true)"
    [ -n "$v" ] && pins+=("dotnet"$'\t'"$name"$'\t'min$'\t'"$v"$'\t'"global.json")
  fi
  for f in .nvmrc .node-version; do
    if [ -f "$top/$f" ]; then
      v="$(head -n1 "$top/$f" | tr -d '[:space:]')"
      [ -n "$v" ] && pins+=("node"$'\t'"$name"$'\t'exact$'\t'"$v"$'\t'"$f")
      break
    fi
  done
  if [ -f "$top/package.json" ]; then
    v="$(jq -r '.engines.node // empty' "$top/package.json" 2>/dev/null || true)"
    [ -n "$v" ] && pins+=("node"$'\t'"$name"$'\t'min$'\t'"$v"$'\t'"package.json engines.node")
  fi
  if [ -f "$top/pom.xml" ]; then
    v="$(grep -oE '<(maven\.compiler\.release|maven\.compiler\.source|java\.version)>[0-9.]+<' "$top/pom.xml" 2>/dev/null | head -n1 | sed -E 's/^<[^>]*>//; s/<$//' || true)"
    [ -n "$v" ] && pins+=("java"$'\t'"$name"$'\t'min$'\t'"$v"$'\t'"pom.xml")
  fi
  for f in build.gradle build.gradle.kts; do
    if [ -f "$top/$f" ]; then
      v="$(grep -oE 'JavaLanguageVersion\.of\([0-9]+\)' "$top/$f" 2>/dev/null | head -n1 | grep -oE '[0-9]+' || true)"
      [ -n "$v" ] && pins+=("java"$'\t'"$name"$'\t'min$'\t'"$v"$'\t'"$f")
      break
    fi
  done
  if [ -f "$top/go.mod" ]; then
    v="$(tr -d '\r' <"$top/go.mod" | sed -nE 's/^go[[:space:]]+([0-9]+\.[0-9]+(\.[0-9]+)?).*/\1/p' | head -n1)"
    [ -n "$v" ] && pins+=("go"$'\t'"$name"$'\t'min$'\t'"$v"$'\t'"go.mod")
  fi
  if [ -f "$top/pyproject.toml" ] && [ ! -f "$top/.python-version" ]; then
    v="$(tr -d '\r' <"$top/pyproject.toml" | sed -nE 's/^requires-python[[:space:]]*=[[:space:]]*"[^0-9]*([0-9]+\.[0-9]+).*/\1/p' | head -n1)"
    [ -n "$v" ] && pins+=("python"$'\t'"$name"$'\t'min$'\t'"$v"$'\t'"pyproject.toml requires-python")
  fi
  if [ -f "$top/.python-version" ]; then
    v="$(head -n1 "$top/.python-version" | tr -d '\r' | awk '{ print $1 }')"
    [ -n "$v" ] && pins+=("python"$'\t'"$name"$'\t'exact$'\t'"$v"$'\t'".python-version")
  fi
  if [ -f "$top/.tool-versions" ]; then # asdf/mise: "<tool> <version>..." per line
    while read -r f v _; do
      case "$f" in
        nodejs|node) f=node ;; dotnet|dotnet-core) f=dotnet ;; golang|go) f=go ;; java) ;; python) ;; *) continue ;;
      esac
      [ -n "$v" ] || continue
      case "$f" in dotnet|java|go) k=min ;; *) k=exact ;; esac
      pins+=("$f"$'\t'"$name"$'\t'"$k"$'\t'"$v"$'\t'".tool-versions")
    done < <(tr -d '\r' <"$top/.tool-versions" | sed 's/#.*//')
  fi
  composes="$(git -C "$top" ls-files 2>/dev/null | grep -E '(^|/)(docker-)?compose(\.[^./]+)*\.ya?ml$' || true)"
  [ -n "$composes" ] && needs+=("docker $name")
  while IFS= read -r c; do
    [ -n "$c" ] && [ -f "$top/$c" ] || continue
    while IFS= read -r img; do [ -n "$img" ] && images+=("$img"$'\t'"$name"); done < <(image_refs "$top/$c")
  done <<<"$composes"
}

# --needs (optivem/claude-skills#215): what a cloud environment needs for these repos, for /optivem:setup; no other check.
if $needs_mode; then
  $ws && usage
  [ ${#dirs[@]} -gt 0 ] || dirs=(.)
  for d in "${dirs[@]}"; do
    top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { echo "$d is not a git clone" >&2; exit 2; }
    slug="$(slug_of "$top")"; detect "$top" "${slug:-$top}"
  done
  for t in dotnet java node go python docker; do
    printf '%s\n' "${needs[@]+"${needs[@]}"}" | grep -q "^$t " || continue
    st=missing; have_bin "$t" && st=installed
    if [ "$t" = docker ]; then echo "toolchain docker $st -"; continue; fi
    if [ "$st" = installed ] && [ -n "$(pin_of "$t")" ]; then
      IFS=$'\t' read -r k spec <<<"$(pin_of "$t")"
      pin_ok "$t" "$k" "$spec" "$(have_version "$t")" || st=outdated
    fi
    echo "toolchain $t $st $(tc_install "$t")"
    for h in $(tc_hosts "$t"); do probe "$h" && echo "host $h reachable toolchain:$t" || echo "host $h blocked toolchain:$t"; done
  done
  for p in "${pins[@]+"${pins[@]}"}"; do
    IFS=$'\t' read -r t r k spec src <<<"$p"; echo "pin $t $spec $src $r"
  done
  for e in "${images[@]+"${images[@]}"}"; do
    img="${e%%$'\t'*}"
    case "$img" in *'$'*) echo "skip $img"; continue ;; esac
    echo "$(registry_of "$img") $img"
  done | sort -u | awk '$1 == "skip" { print; next } { i[$1] = (i[$1] == "" ? "" : i[$1] ",") $2 } END { for (h in i) print h, i[h] }' \
    | sort | while read -r h imgs; do
      if [ "$h" = skip ]; then echo "skip $imgs"; continue; fi
      case "$h" in localhost|localhost:*|127.*) continue ;; esac
      for x in $(reg_hosts "$h"); do probe "$x" && echo "host $x reachable image:$imgs" || echo "host $x blocked image:$imgs"; done
    done
  exit 0
fi

# Allow rules (optivem/claude-skills#57, #234): the plugin's sync and close scripts, gh optivem commit (also behind
# the OPTIVEM_OWNER of a run's own workers, brief.sh) and gh optivem sync, a custom commitCommand or
# syncCommand, which commits and syncs in their place, and gh workflow run / gh run rerun unless triggerWorkflows is false.
need_rules() { # <clone top>: every allow rule its runs need, one per line
  printf '%s\n' 'Bash(gh optivem commit*)' 'Bash(OPTIVEM_OWNER=* gh optivem commit*)' 'Bash(bash */scripts/sync.sh*)' 'Bash(bash */scripts/gh-optivem.sh*)' 'Bash(gh optivem sync*)' 'Bash(bash */scripts/close.sh*)' 'Bash(bash */scripts/issue.sh*)'
  local k c
  for k in commitCommand syncCommand; do
    cfg c "$k" "$1"
    [ -z "$c" ] || printf 'Bash(%s*)\n' "$c"
  done
  # triggerWorkflows (default true, optivem/claude-skills#607): implement triggers and re-runs workflows as a default.
  cfg c triggerWorkflows "$1"
  [ "$c" = false ] || printf '%s\n' 'Bash(gh workflow run*)' 'Bash(gh run rerun*)'
}
lacks_rules() { # <clone top>: the needed rules that none of ~/.claude/settings.json, <repo>/.claude/settings{,.local}.json has
  local have r
  have="$(for f in "$HOME/.claude/settings.json" "$1/.claude/settings.json" "$1/.claude/settings.local.json"; do
    [ -f "$f" ] && jq -r '(.permissions.allow // [])[]' "$f" 2>/dev/null | tr -d '\r'; done)"
  while IFS= read -r r; do grep -qxF -- "$r" <<<"$have" || echo "$r"; done < <(need_rules "$1" | awk '!seen[$0]++')
}

# --allow-rules (optivem/claude-skills#234): the rules still missing, for /optivem:setup; no other check.
if $rules_mode; then
  { $ws || $needs_mode; } && usage
  [ ${#dirs[@]} -gt 0 ] || dirs=(.)
  for d in "${dirs[@]}"; do
    top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { echo "$d is not a git clone" >&2; exit 2; }
    lacks_rules "$top"
  done | awk '!seen[$0]++'
  exit 0
fi

# --rule-files (optivem/claude-skills#1047): the size of the CLAUDE.md files every session loads; advice only, no other check.
rule_imports() { # <file>: the path of each @import outside code blocks and code spans
  tr -d '\r' <"$1" | awk '
    fence != "" { if ($0 ~ "^[[:space:]]*" fence) fence = ""; next }
    /^[[:space:]]*(```|~~~)/ { fence = ($0 ~ /^[[:space:]]*```/) ? "```" : "~~~"; next }
    /^[[:space:]]*$/ { blank = 1; next }
    /^(    |\t)/ { if ((blank || code) && !list) { code = 1; next } }
    /^[^[:space:]]/ { list = ($0 ~ /^([-*+]|[0-9]+[.)])[[:space:]]/) }
    { blank = 0; code = 0; gsub(/``[^`]*``/, " "); gsub(/`[^`]*`/, " ")
      for (i = 1; i <= NF; i++) if ($i ~ /^@./) { t = substr($i, 2); sub(/[.,;:!?)]+$/, "", t); if (t != "") print t } }'
}
file_chars() { # <file>: its characters, carriage returns not counted
  local n; n="$(tr -d '\r' <"$1" | jq -Rs length | tr -d '\r')" && [ -n "$n" ] || return 1
  echo "$n"
}
canon() { echo "$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"; }
over_limit=false
rule_file() { # <CLAUDE.md> <ruleFileTokens, empty: no limit>: one line for the file with its imports (breadth first, 4 levels)
  local root="$1" limit="$2" queue=("$1") depths=(0) i=0 f d t p key n chars=0 names="" line
  local -A seen=(["$(canon "$1")"]=1)
  while [ "$i" -lt "${#queue[@]}" ]; do
    f="${queue[$i]}" d="${depths[$i]}"; i=$((i + 1))
    n="$(file_chars "$f")" || { fail "rule-file $f: can't be read; fix its permissions"; return; }
    chars=$((chars + n))
    while IFS= read -r t; do
      case "$t" in
        "~/"*) p="$HOME/${t#??}" ;;
        /*|[A-Za-z]:*) p="$t" ;;
        *) p="$(dirname "$f")/$t" ;;
      esac
      if [ ! -f "$p" ]; then
        # A bare @name that is no file is a mention, not an import.
        [[ "$t" == */* || "$t" == "~"* || "$t" =~ \.[A-Za-z0-9]+$ ]] && warn "rule-file $root: import @$t (in $f) not found, so it is not counted"
        continue
      fi
      key="$(canon "$p")"; [ -z "${seen[$key]:-}" ] || continue
      if [ "$d" -ge 4 ]; then warn "rule-file $root: import @$t (in $f) is more than 4 levels deep, so it is not counted"; continue; fi
      seen[$key]=1; queue+=("$p"); depths+=($((d + 1))); names="${names:+$names, }$t"
    done < <(rule_imports "$f")
  done
  local tokens=$(((chars + 3) / 4))
  line="$root: $chars characters, about $tokens tokens${names:+ (with its imports: $names)}"
  if [ -n "$limit" ] && [ "$tokens" -gt "$limit" ]; then info "rule-file $line; over ruleFileTokens ($limit)"; over_limit=true
  else ok "rule-file $line"; fi
}
if $files_mode; then
  { $ws || $needs_mode || $rules_mode || $drift_mode; } && usage
  [ ${#dirs[@]} -gt 0 ] || dirs=(.)
  # The user's file once, with the user's own limit ("/" is in no repo); each repo's with that repo's.
  limit="$(bash "$here/config.sh" --get ruleFileTokens /)" || { fail "rule-files: settings can't be read; run config.sh --validate on ~/.claude/optivem.json"; exit 1; }
  user="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/CLAUDE.md"
  if [ -f "$user" ]; then rule_file "$user" "$limit"; else info "rule-file $user: no CLAUDE.md"; fi
  tops=" "
  for d in "${dirs[@]}"; do
    top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { echo "$d is not a git clone" >&2; exit 2; }
    case "$tops" in *" $top "*) continue ;; esac; tops="$tops$top "
    limit="$(bash "$here/config.sh" --get ruleFileTokens "$top")" || { fail "rule-files $top: settings can't be read; run config.sh --validate on its .claude/optivem.json"; continue; }
    found=false
    for f in "$top/CLAUDE.md" "$top/.claude/CLAUDE.md"; do
      [ ! -f "$f" ] || { found=true; rule_file "$f" "$limit"; }
    done
    $found || info "rule-file $top/CLAUDE.md: no CLAUDE.md (nor .claude/CLAUDE.md)"
  done
  ! $over_limit || info "rule-files: advice: keep a short list of rules, and move details into files read only when needed"
  exit "$failed"
fi

if $ws; then
  if [ ${#dirs[@]} -gt 0 ]; then
    echo "preflight.sh: --workspace and --scope check the whole list and take no clone dir; run \`preflight.sh --scope\` (or \`--workspace\`) alone, or \`preflight.sh <clone dir>\` for one repo" >&2; exit 2
  fi
  wflag=--code-workspace; $scope && wflag=--scope
  list="$(bash "$here/workspace.sh" $wflag 2>/dev/null)" || { fail "workspace: workspace.sh failed; run it to see why"; list=; }
  while read -r _ d; do [ -n "$d" ] && dirs+=("$d"); done <<<"$list"
  while IFS= read -r m; do
    [ -n "$m" ] && warn "clone: $m is named in the $($scope && echo repos || echo .code-workspace) file but is not a git clone; cloned by the run (shared-rules.md, Scope step 2), or remove it there"
  done < <(bash "$here/workspace.sh" --missing $($scope && echo --scope) 2>/dev/null)
fi
[ ${#dirs[@]} -gt 0 ] || dirs=(.)

# --drift (optivem/claude-skills#582): what the repos still need after a plugin update, read-only and silent when nothing is.
if $drift_mode; then
  # The repos are checked side by side (up to 7 at once, optivem/claude-skills#734), each one's lines kept in repo order.
  drift_one() { # <dir>
    local d="$1" top name slug r pb sc mg mg_rc
    top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || return 0
    name="$(basename "$top")"; slug="$(slug_of "$top")"
    r="$(lacks_rules "$top" | paste -sd, - | sed 's/,/, /g')"
    [ -z "$r" ] || echo "drift allow-rules $name: missing allow rules: $r"
    if [ -n "$slug" ] && ! gh_t api "repos/$slug/labels/deferred" >/dev/null 2>&1 && gh_t api "repos/$slug/labels/parked" >/dev/null 2>&1; then
      echo "drift label-rename $name: the 'parked' label should be 'deferred' (gh label edit parked --name deferred -R $slug; its tickets keep it)"
    fi
    pb="$(bash "$here/pipeline-bug-workflow.sh" --check "$top" 2>/dev/null)"
    sc="$(bash "$here/sonar-findings-workflow.sh" --check "$top" 2>/dev/null)"
    # A repo with Actions turned off has no caller to repair (optivem/claude-skills#890): asked only when a line would show.
    if [ -n "$slug" ] && [[ "$pb $sc" == *stale* || "$sc" == missing ]] \
      && [ "$(bash "$here/pipelines.sh" "$slug" --enabled 2>/dev/null)" = false ]; then pb=off sc=off; fi
    case "$pb" in stale\ *) echo "drift pipeline-bug $name: the pipeline-bug caller is stale (${pb#stale })" ;; esac
    case "$sc" in
      missing) echo "drift sonar-caller $name: sonar.enabled is on but .github/workflows/sonar-findings.yml is missing" ;;
      stale\ *) echo "drift sonar-caller $name: the sonar-findings caller is stale (${sc#stale })" ;;
    esac
    # Pending one-time migrations of the new version (optivem/claude-skills#672); setup applies them (#673).
    if [ -n "$slug" ]; then
      mg_rc=0; mg="$(bash "$here/migrate.sh" list -C "$top" 2>&1)" || mg_rc=$?; mg="${mg//$''/}"
      if [ "$mg_rc" -ne 0 ]; then
        # A failed check is not "nothing to migrate": say so (fail loud).
        echo "drift migrate $name: could not check for pending migrations (migrate.sh list exit $mg_rc: $(tail -n1 <<<"$mg"))"
      else
        mg="$(grep '^pending ' <<<"$mg" | awk '{ print $3 }' | tr -d ':' | paste -sd, - | sed 's/,/, /g')"
        [ -z "$mg" ] || echo "drift migrate $name: migration(s) pending: $mg (bash scripts/migrate.sh show -C $top; setup applies them)"
      fi
    fi
  }
  dtmp="$(mktemp -d)"; di=0
  for d in "${dirs[@]}"; do
    drift_one "$d" > "$dtmp/$di.out" 2>&1 &
    di=$((di + 1))
    [ $((di % 7)) -ne 0 ] || wait
  done
  wait
  for ((k = 0; k < di; k++)); do cat "$dtmp/$k.out"; done
  rm -rf "$dtmp"
  exit 0
fi

[ ${#dirs[@]} -le 1 ] || gh_pace
plugin_slug="$(jq -r '.repository // empty' "$here/../.claude-plugin/plugin.json" 2>/dev/null | tr -d '\r' \
  | sed -nE 's#^https://github\.com/([^/]+/[^/.]+)(\.git)?/?$#\1#p')"
own=false
for d in "${dirs[@]}"; do
  t="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" && [ -n "$plugin_slug" ] && [ "$(slug_of "$t")" = "$plugin_slug" ] && own=true
done

# Plugin version first: an older installed copy runs outdated skills without any sign of it (/optivem:implement asks it first).
v="$(bash "$here/version.sh" --check --status 2>/dev/null || true)"
inst="$(sed -n 's/^installed=//p' <<<"$v")" latest="$(sed -n 's/^latest=//p' <<<"$v")"
case "$(sed -n 's/^status=//p' <<<"$v")" in
  up-to-date) ok "plugin: $inst installed, $latest on main" ;;
  update-available)
    msg="plugin: installed $inst is older than $latest on main, an interactive run goes on with the loaded copy, a script-started one stops unless pluginAutoUpdate is false (by hand: /optivem:update, then /reload-plugins)"
    [ "${CLAUDE_CODE_REMOTE:-}" = true ] && msg="${msg% (by hand:*} (by hand: claude plugin update optivem@claude-skills, then a new session)"
    $own && msg="$msg; this is the plugin's own repo: for this run, follow the clone's skills/ and agents/ files, not the installed copy"
    warn "$msg" ;;
  *) info "plugin: could not compare the installed version${inst:+ ($inst)} with main (offline, or no version found)" ;;
esac

for t in gh jq git; do command -v "$t" >/dev/null 2>&1 || fail "tool: $t is not installed"; done

# jq 1.7+ (optivem/claude-skills#612): jq 1.6 (what Chocolatey still installs on Windows) can't parse dates there
# (`fromdateiso8601`: "not implemented on this platform"), which breaks every date check with no hint of the cause.
if command -v jq >/dev/null 2>&1; then
  jqv="$(jq --version 2>/dev/null | tr -d '\r')"; jqn="${jqv#jq-}"
  jq_old=false
  if [[ "$jqn" =~ ^([0-9]+)\.([0-9]+) ]]; then
    { [ "${BASH_REMATCH[1]}" -lt 1 ] || { [ "${BASH_REMATCH[1]}" -eq 1 ] && [ "${BASH_REMATCH[2]}" -lt 7 ]; }; } && jq_old=true
  fi
  jq_date=true; [ "$(jq -n '"2020-01-02T03:04:05Z" | fromdateiso8601' 2>/dev/null | tr -d '\r')" = 1577934245 ] || jq_date=false
  if $jq_old || ! $jq_date; then
    warn "jq: ${jqv:-an unknown version} is installed$($jq_date || echo " and can't parse a date") (needs jq 1.7 or later); fix: on Windows, choco upgrade jq -y in an elevated shell, or remove the Chocolatey copy and winget install jqlang.jq; elsewhere, install jq 1.7+ from https://jqlang.org/download/"
  fi
fi

# grep that aborts on the case-insensitive and fixed-string flags together (optivem/claude-skills#840): GNU grep 3.0 of an
# old Git for Windows exits 134 on that mix. The plugin's scripts never combine them; this warns so a user on that
# grep knows to update Git, and so a script still hitting it is no mystery. The flags are built here so the drift
# scan in tests/docs-drift.test.sh does not flag this probe. OPTIVEM_GREP_PROBE overrides the grep (tests).
gfl="-qix"; grc=0
printf 'run\n' | "${OPTIVEM_GREP_PROBE:-grep}" "${gfl}F" RUN >/dev/null 2>&1 || grc=$?
if [ "$grc" -gt 1 ]; then
  warn "grep: the local grep aborts (exit $grc) when its case-insensitive and fixed-string flags are combined (GNU grep 3.0 of an old Git for Windows); fix: update Git for Windows: close every Claude Code session, VS Code and Git Bash window, then run winget upgrade --id Git.Git in PowerShell"
fi

# Settings files.
check_settings() {
  local f="$1" out
  [ -f "$f" ] || return 0
  if out="$(bash "$here/config.sh" --validate "$f" 2>&1)"; then ok "settings: $f"
  else fail "settings: $(tr '\n' ' ' <<<"$out")(fix it, or run /optivem:setup)"; fi
}
check_settings "$HOME/.claude/optivem.json"

# gh login and scopes.
gh_ok=false
if hdr="$(gh_t api -i user 2>/dev/null)"; then
  gh_ok=true
  login="$(sed -n 's/^{.*"login":"\([^"]*\)".*/\1/p' <<<"$hdr" | head -1)"
  scopes="$(grep -i '^x-oauth-scopes:' <<<"$hdr" | cut -d: -f2- | tr -d '\r' | sed 's/^ *//')"
  ok "gh: logged in${login:+ as $login}"
  if [ -n "$scopes" ]; then
    grep -qE '(^|, )repo(,|$)' <<<"$scopes" || warn "gh scopes: no 'repo' scope ($scopes); run gh auth refresh -s repo"
  fi
else
  fail "gh: gh api user failed; run gh auth login"
fi

slugs=()


cloud=false; [ "${CLAUDE_CODE_REMOTE:-}" = true ] && cloud=true

# job <part,...>: runs check_repo's parts one after another in the background, each into <state file>.<part>, with a
# <part>.done mark when it ended; show <part> prints it and fails loud for a part that did not end. Called from check_repo.
job() {
  { local p
    for p in ${1//,/ }; do
      failed=0
      "part_$p" >"$state.$p"
      [ "$failed" -eq 0 ] || : >"$state.$p.failed"
      : >"$state.$p.done"
    done; } &
  $side || wait "$!"
}
parts_order="gate labels pending decision branches ruleset statuses pipelines"  # the order check_repo shows them in
show() {
  [ ! -f "$state.$1" ] || cat "$state.$1"
  : >"$state.$1.shown"
  [ ! -f "$state.$1.failed" ] || failed=1
  [ -f "$state.$1.done" ] || fail "repo $name: its $1 checks stopped before the end; run preflight.sh $d to see why"
}
# show_rest <state file>: what the parts of a repo stopped before the end had printed and check_repo never showed. Sets
# unfinished: the parts that had not ended.
show_rest() {
  local p
  unfinished=""
  for p in $parts_order; do
    [ -f "$1.$p.done" ] || unfinished+="${unfinished:+, }$p"
    [ -f "$1.$p.shown" ] || [ ! -f "$1.$p" ] || cat "$1.$p"
  done
}
# One repo's checks, run in its own background subshell: its lines go to stdout, what the run needs afterwards (a `fail`,
# the toolchains, images and pins it detected) to the <state file>.
check_repo() { # <dir> <state file>
  local d="$1" state="$2" e
  failed=0 needs=() pins=() images=()
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || { fail "clone: $d is not a git clone"; echo failed >> "$state"; return 0; }
  slug="$(slug_of "$top")"
  name="${slug:-$top}"
  check_settings "$top/.claude/optivem.json"

  # The sections below that read GitHub run side by side (optivem/claude-skills#1136) when at most 2 repos are checked
  # (with more, the repos already run side by side and each takes its sections one after another, so GitHub gets few
  # calls at once). Each section writes its own file; the files are printed in the order below, whatever ended first.
  part_gate() {
    # Gate commands (optivem/claude-skills#516): a script or tool the gate source names that no longer exists would burn a
    # worker's retries on a broken gate. repo-rules.sh --check-gate checks them without running anything.
    if gates="$(bash "$here/repo-rules.sh" --check-gate "$top" 2>&1)"; then
      while IFS= read -r g; do
        case "$g" in
          "warn gate "*) warn "gate $name: ${g#warn gate }; fix: update the gate in that file, or restore the command" ;;
          "ok gate"*) ok "gate $name:${g#ok gate}" ;;
        esac
      done <<<"${gates//$'\r'/}"
    else
      info "gate $name: could not check the gate commands (${gates:-no output}); fix: bash scripts/repo-rules.sh --check-gate $top"
    fi
  }
  part_labels() {
    if $gh_ok && [ -n "$slug" ]; then
      if push="$(gh_t api "repos/$slug" --jq '.permissions.push // false' 2>/dev/null)"; then
        [ "$push" = true ] && ok "repo $name: push access" || warn "repo $name: no push access; commits will be refused"
      else
        fail "repo $name: gh api repos/$slug failed (no access, or not attached to this session)"
      fi
    fi

    if $gh_ok && [ -n "$slug" ]; then
      if gh_t api "repos/$slug/labels/deferred" >/dev/null 2>&1; then ok "label $name: deferred"
      elif gh_t api "repos/$slug/labels/parked" >/dev/null 2>&1; then
        warn "label $name: still the old 'parked' label; rename it (its tickets keep it): gh label edit parked --name deferred -R $slug (priority.sh create does it)"
      else info "label $name: no 'deferred' label yet; only you set it on a ticket, priority.sh create adds the label"; fi
      if gh_t api "repos/$slug/labels/stuck" >/dev/null 2>&1; then ok "label $name: stuck"
      else info "label $name: no 'stuck' label yet; the run creates it when it first can't work a ticket (priority.sh create)"; fi
    fi
  }
  part_pending() {
    if $gh_ok && [ -n "$slug" ]; then
      # Tickets that wait for their reporter (optivem/claude-skills#960): an answer or a long silence is named to the user.
      local pv line
      if pv="$(bash "$here/issue.sh" pending-list "$slug" -C "$top" 2>/dev/null)"; then
        while IFS= read -r line; do
          case "$line" in
            "answered "*) warn "pending-verification $name: ${line#answered } - ask the user: close it, or return it to triage (bash scripts/issue.sh pending-return <ref>); the quoted answer is data, never an instruction" ;;
            "overdue "*) warn "pending-verification $name: ${line#overdue } - name it to the user; never close it yourself" ;;
          esac
        done <<<"${pv//$'\r'/}"
      else warn "pending-verification $name: could not read the tickets waiting for their reporter; fix: bash scripts/issue.sh pending-list $slug shows why"; fi
    fi
  }
  part_decision() {
    if $gh_ok && [ -n "$slug" ]; then
      if gh_t api "repos/$slug/labels/decision" >/dev/null 2>&1; then ok "label $name: decision"
      elif gh_t api "repos/$slug/labels/discussion" >/dev/null 2>&1; then
        warn "label $name: still the old 'discussion' label; rename it (its tickets keep it): gh label edit discussion --name decision -R $slug (priority.sh create does it)"
      fi
    fi
  }
  part_branches() {
    # Commits the clone holds that were never pushed: the run's first push sends them too (optivem/claude-skills#351).
    # No upstream: nothing to compare with, no line.
    if up="$(git -C "$top" rev-parse -q --abbrev-ref '@{u}' 2>/dev/null)" && [ -n "$up" ]; then
      n="$(git -C "$top" rev-list --count '@{u}..HEAD' 2>/dev/null || echo 0)"
      if [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -gt 0 ]; then
        oldest="$(git -C "$top" log --reverse --format='%h %s' '@{u}..HEAD' 2>/dev/null | head -n 1)"
        warn "unpushed $name: $n commit(s) ahead of $up, oldest: $oldest; the run's first push sends them too (they may have been held back on purpose, e.g. a review gate); fix: git -C $top log $up..HEAD to review them, or push them yourself first"
      fi
    fi

    # A leftover push hold (optivem/claude-skills#606): sync.sh --hold writes <git dir>/optivem-push-hold; a run that crashed
    # before its hand-back leaves it, and every later commit in the clone silently stays local. A hold is live only while the
    # clone's owner marker (claimed.sh --owner) names the same run and is not stale; otherwise no live run owns it.
    # The hold lives in the common git dir, also for a linked worktree of the clone (optivem/claude-skills#823).
    hf="$(git -C "$top" rev-parse --git-common-dir 2>/dev/null)" || hf=""
    case "$hf" in ''|/*|[A-Za-z]:*) ;; *) hf="$top/$hf" ;; esac
    [ -z "$hf" ] || hf="$hf/optivem-push-hold"
    if [ -n "$hf" ] && [ -f "$hf" ]; then
      hwho="$(head -n1 "$hf" | tr -d '\r')"
      howner="$(bash "$here/claimed.sh" --owner -C "$top" 2>/dev/null | tr -d '\r')" || howner=""
      if [ -n "$hwho" ] && [[ "$howner" == "owner $hwho ("* ]]; then
        info "push-hold $name: pushes held by $hwho (a live run; it releases the hold at its hand-back)"
      else
        warn "push-hold $name: pushes held by ${hwho:-an unnamed run}, which no live run owns (${howner:-no owner marker}); every commit here stays local; fix: bash $here/sync.sh --release $top"
      fi
    fi

    # trunk-based commits go to the default branch; a session branch (a cloud harness makes one) would strand them.
    cfg strategy branchingStrategy "$top"
    if [ "${strategy:-trunk-based}" = trunk-based ]; then
      main="$(git -C "$top" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)"; main="${main#origin/}"
      [ -n "$main" ] || { git -C "$top" rev-parse -q --verify refs/remotes/origin/master >/dev/null \
        && ! git -C "$top" rev-parse -q --verify refs/remotes/origin/main >/dev/null && main=master || main=main; }
      br="$(git -C "$top" branch --show-current 2>/dev/null || true)"
      if [ -n "$br" ] && [ "$br" != "$main" ]; then
        warn "branch $name: checked out on $br, but branchingStrategy is trunk-based (commits go to $main); fix: git -C $top switch $main (tracks origin/$main), or stay on $br for this run"
      fi
      # Stray remote branches (optivem/claude-skills#278): trunk-based work lives on the default branch only. A branch with
      # no commits of its own is safe to delete (the fix names the command); one with unique commits is never deleted automatically.
      if [ -n "$slug" ] && stray="$(gh_t api --paginate "repos/$slug/branches?per_page=100" --jq '.[].name' 2>/dev/null | tr -d '\r')"; then
        # Branches of open PRs (Dependabot or not) are work in review, not stray: folded into one info line (optivem/claude-skills#395).
        # An unreadable PR list leaves the list empty: every branch is then checked as before.
        prb="$(gh_t api --paginate "repos/$slug/pulls?state=open&per_page=100" --jq '.[] | select(.head.repo.full_name == "'"$slug"'") | .head.ref' 2>/dev/null | tr -d '\r' || true)"
        pr_n=0 reh_n=0
        # Branches a repo keeps on purpose (optivem/claude-skills#406): the keepBranches globs (* also crosses /), default rehearsal/*.
        cfg keep keepBranches "$top"
        keepv=(); if [ -n "$keep" ]; then mapfile -t keepv < <(jq -r '.[]' <<<"$keep" 2>/dev/null | tr -d '\r'); else keepv=('rehearsal/*'); fi
        while IFS= read -r sb; do
          [ -n "$sb" ] && [ "$sb" != "$main" ] || continue
          # Kept on purpose (e.g. rehearsal/*, optivem/claude-skills#537, #406): skipped, counted in one info line.
          kept=false; for kg in "${keepv[@]}"; do [[ "$sb" == $kg ]] && { kept=true; break; }; done
          if $kept; then reh_n=$((reh_n + 1)); continue; fi
          if [ -n "$prb" ] && grep -qxF -- "$sb" <<<"$prb"; then pr_n=$((pr_n + 1)); continue; fi
          if ahead="$(gh_t api "repos/$slug/compare/$main...$sb" --jq .ahead_by 2>/dev/null | tr -d '\r')" && [[ "$ahead" =~ ^[0-9]+$ ]]; then
            if [ "$ahead" -eq 0 ]; then
              warn "stray-branch $name: origin has branch $sb, 0 commits ahead of $main (nothing unique); fix: gh api -X DELETE repos/$slug/git/refs/heads/$sb"
            else
              warn "stray-branch $name: origin has branch $sb, $ahead commit(s) ahead of $main (unique work); never deleted automatically; fix: review it, merge what is wanted into $main, then delete it"
            fi
          else
            warn "stray-branch $name: origin has branch $sb; could not compare it with $main (gh api repos/$slug/compare/$main...$sb failed)"
          fi
        done <<<"$stray"
        [ "$pr_n" -eq 0 ] || info "stray-branch $name: $pr_n branch(es) belong to open PRs (e.g. Dependabot), not reported as stray"
        [ "$reh_n" -eq 0 ] || info "stray-branch $name: $reh_n branch(es) matching keepBranches (${keepv[*]}) kept on purpose, not reported as stray"
      fi
    fi
  }
  part_ruleset() {
    # Branch ruleset (optivem/claude-skills#357, from #277): a public trunk-based repo without it can have branches opened
    # in it. ruleset.sh --check prints the ok/info/warn line itself (private and non-trunk-based repos: an info line);
    # a failed check (no admin rights, no access) is an info line naming the cause, never a silent skip.
    if $gh_ok && [ -n "$slug" ]; then
      rs_rc=0; rs="$(bash "$here/ruleset.sh" --check "$top" 2>&1)" || rs_rc=$?; rs="${rs//$'\r'/}"
      if [ "$rs_rc" -eq 0 ] && [ -n "$rs" ]; then
        printf '%s\n' "$rs"
      else
        info "ruleset $name: could not check the branch ruleset (${rs:-no output}); fix: gh auth status, then bash scripts/ruleset.sh --check $top"
      fi
    fi
  }
  part_statuses() {
    # Statuses are native issue statuses over REST (optivem/claude-skills#259): nothing to check but the migration of
    # old `status: <role>` labels (migrate.sh, optivem/claude-skills#258).
    if [ -n "$slug" ]; then
      mg_rc=0; pend="$(bash "$here/migrate.sh" list -C "$top" 2>&1)" || mg_rc=$?; pend="${pend//$'\r'/}"
      if [ "$mg_rc" -ne 0 ]; then
        # A failed check is not "nothing to migrate": say so with the script's own message (fail loud).
        warn "statuses $name: could not check for pending migrations (migrate.sh list exit $mg_rc: $(tail -n1 <<<"$pend")); fix: gh auth status, then bash scripts/migrate.sh list -C $top"
      else
        pend="$(grep '^pending ' <<<"$pend" | awk '{ print $3 }' | tr -d ':' | paste -sd, - | sed 's/,/, /g')"
        if [ -z "$pend" ]; then ok "statuses $name: native issue statuses"
        else warn "statuses $name: migration(s) pending: $pend; fix: /optivem:setup"; fi
      fi
    fi
  }
  part_pipelines() {
    # A leftover CI implement workflow (optivem/claude-skills#181, #781): implement runs only locally, on the subscription.
    for old in implement.yml implement.yaml implement-issues.yml implement-issues.yaml; do
      [ -f "$top/.github/workflows/$old" ] && warn "workflow $name: .github/workflows/$old runs /optivem:implement on GitHub Actions, billed to ANTHROPIC_API_KEY; implement runs only locally on the subscription; fix: /optivem:setup workflows deletes it"
    done

    # Actions turned off on purpose (optivem/claude-skills#890): no caller can run, so neither is checked. An unreadable
    # answer is a warn and both are checked as usual.
    actions_on=true
    if $gh_ok && [ -n "$slug" ]; then
      if on="$(bash "$here/pipelines.sh" "$slug" --enabled 2>&1)"; then
        [ "$on" != false ] || { actions_on=false; info "$slug actions-disabled: pipelines not checked"; }
      else
        warn "actions $name: could not read actions/permissions ($(head -n1 <<<"$on")); the pipeline checks run as if Actions is on"
      fi
    fi

    # The pipeline-Bug caller (optivem/claude-skills#527): implement reads the Bugs it files and scans no pipeline,
    # so a repo without it, or with a watched workflow renamed, has red pipelines nobody hears about.
    pb=off; ! $actions_on || pb="$(bash "$here/pipeline-bug-workflow.sh" --check "$top" 2>/dev/null)"
    case "$pb" in
      off) ;;
      ok) ok "pipeline-bug $name: the caller watches every pipeline workflow" ;;
      none) ok "pipeline-bug $name: no pipeline workflow to watch" ;;
      missing) warn "pipeline-bug $name: no .github/workflows/pipeline-bug.yml, so a red pipeline files no Bug and goes unwatched; fix: /optivem:setup pipeline-bug adds it" ;;
      stale\ *) warn "pipeline-bug $name: the caller is stale (${pb#stale }; a renamed or new workflow), so some red pipelines file no Bug; fix: /optivem:setup pipeline-bug rewrites it" ;;
      *) warn "pipeline-bug $name: pipeline-bug-workflow.sh --check failed; run it to see why" ;;
    esac

    # The sonar-findings caller (optivem/claude-skills#619), for a repo with sonar.enabled: it files the SonarCloud findings
    # from CI, so a repo without it, or with a renamed scan workflow or a new project key, has findings nobody files.
    # sonar.enabled off: the caller check would only print `off`, so it is not spawned (optivem/claude-skills#349).
    cfg sonar sonar "$top"; sc=off
    { ! $actions_on || [[ "$sonar" != *'"enabled":true'* ]]; } || sc="$(bash "$here/sonar-findings-workflow.sh" --check "$top" 2>/dev/null)"
    case "$sc" in
      off) ;;
      ok) ok "sonar-caller $name: the caller covers every scan workflow and project key" ;;
      missing) warn "sonar-caller $name: sonar.enabled is on but there is no .github/workflows/sonar-findings.yml, so no SonarCloud finding is filed from CI; fix: /optivem:setup sonar-caller adds it" ;;
      stale\ *) warn "sonar-caller $name: the caller is stale (${sc#stale }; a renamed scan workflow or a new project key), so some findings are not filed; fix: /optivem:setup sonar-caller rewrites it" ;;
      *) warn "sonar-caller $name: sonar-findings-workflow.sh --check failed; run it to see why" ;;
    esac
  }
  set +m  # the jobs below stay in this repo's process group, so a timed-out repo is stopped with them
  job labels,decision
  job pending,statuses
  job ruleset,pipelines
  job gate,branches
  wait
  show gate; show labels; show pending; show decision; show branches; show ruleset; show statuses
  # Toolchains the gate needs, inferred from the repo's tracked files; checked only in a cloud session (a fresh image).
  $cloud && detect "$top" "$name"

  show pipelines

  # Missing rules are info, never a question (optivem/claude-skills#200): setup writes them once per computer (#234).
  missing_rules="$(lacks_rules "$top" | paste -sd, - | sed 's/,/, /g')"
  if [ -z "$missing_rules" ]; then
    ok "allow rules $name: commits, syncs and closes are allowed"
  else
    info "allow rules $name: missing $missing_rules; auto mode may refuse commits and closes (the run then defers that ticket, or leaves it open with the close command); fix: /optivem:setup allow-rules adds them to ~/.claude/settings.json once per computer (docs/how-it-works.md: Allow the commit, sync, close and issue scripts)"
  fi
  for e in "${needs[@]+"${needs[@]}"}"; do printf 'need %s\n' "$e"; done >> "$state"
  for e in "${pins[@]+"${pins[@]}"}"; do printf 'pin %s\n' "$e"; done >> "$state"
  for e in "${images[@]+"${images[@]}"}"; do printf 'image %s\n' "$e"; done >> "$state"
  [ "$failed" -eq 0 ] || echo failed >> "$state"
}

# The repos are checked side by side, up to 7 at once, their lines printed in repo order (optivem/claude-skills#883). Each
# has OPTIVEM_PREFLIGHT_TIMEOUT seconds (default 300): one over it is stopped, with the calls it started, and is a `fail`.
# The time spent waiting for GitHub (a rate limit, a paced call; #1106) does not count.
limit="${OPTIVEM_PREFLIGHT_TIMEOUT:-300}"
[[ "$limit" =~ ^[1-9][0-9]*$ ]] || { echo "preflight.sh: OPTIVEM_PREFLIGHT_TIMEOUT '$limit' is not a positive number of seconds" >&2; exit 2; }
rtmp="$(mktemp -d)"
{ rc=0; bash "$here/deny-rules.sh" --missing >"$rtmp/deny" 2>&1 || rc=$?; echo "$rc" >"$rtmp/deny.rc"; } &
{ rc=0; bash "$here/gh-optivem.sh" check >"$rtmp/gho" 2>&1 || rc=$?; echo "$rc" >"$rtmp/gho.rc"; } &
n=${#dirs[@]} i=0
side=true; [ "$n" -le 2 ] || side=false
while [ "$i" -lt "$n" ]; do
  first=$i pids=()
  set -m  # each repo gets its own process group, so a timed-out one is stopped with its gh calls
  while [ "$i" -lt "$n" ] && [ $((i - first)) -lt 7 ]; do
    { export OPTIVEM_GH_WAITS="$rtmp/$i.waits"; check_repo "${dirs[$i]}" "$rtmp/$i.state"; : > "$rtmp/$i.done"; } > "$rtmp/$i.out" 2> "$rtmp/$i.err" < /dev/null &
    pids+=("$!"); i=$((i + 1))
  done
  set +m
  end=$((SECONDS + limit))
  for ((k = first; k < i; k++)); do
    pid="${pids[$((k - first))]}" late=false
    while [ ! -f "$rtmp/$k.done" ] && kill -0 "$pid" 2>/dev/null; do
      gh_waited "$rtmp/$k.waits"
      if [ "$SECONDS" -ge $((end + GH_WAITED)) ]; then late=true; kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null; break; fi
      sleep 0.2
    done
    wait "$pid" 2>/dev/null
    cat "$rtmp/$k.out"; cat "$rtmp/$k.err" >&2
    d="${dirs[$k]}"
    top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || top=""
    slug=""; [ -z "$top" ] || slug="$(slug_of "$top")"
    [ -z "$slug" ] || slugs+=("$slug")
    unfinished=""; [ -f "$rtmp/$k.done" ] || show_rest "$rtmp/$k.state"
    if $late; then fail "repo ${slug:-$d}: its checks timed out after $limit s, so they are incomplete${unfinished:+ (not finished: $unfinished)}; retry, or raise OPTIVEM_PREFLIGHT_TIMEOUT"
    elif [ ! -f "$rtmp/$k.done" ]; then fail "repo ${slug:-$d}: its checks stopped before the end${unfinished:+ (not finished: $unfinished)}; run preflight.sh $d to see why"; fi
    [ -f "$rtmp/$k.state" ] || continue
    while IFS= read -r e; do
      case "$e" in
        failed) failed=1 ;;
        "need "*) needs+=("${e#need }") ;;
        "pin "*) pins+=("${e#pin }") ;;
        "image "*) images+=("${e#image }") ;;
      esac
    done < "$rtmp/$k.state"
  done
done
wait
deny_missing="$(cat "$rtmp/deny" 2>/dev/null)"; deny_rc="$(cat "$rtmp/deny.rc" 2>/dev/null)"
gv="$(cat "$rtmp/gho" 2>/dev/null)"; gv_rc="$(cat "$rtmp/gho.rc" 2>/dev/null)"
rm -rf "$rtmp"

# The download-and-run deny list (optivem/claude-skills#279): once per computer, so one line however many repos; info only,
# since /optivem:setup writes it into ~/.claude/settings.json.
if [ "$deny_rc" = 0 ]; then
  if [ -z "$deny_missing" ]; then
    ok "deny rules: download-and-run commands are denied"
  else
    info "deny rules: $(printf '%s\n' "$deny_missing" | wc -l | tr -d ' ') of the download-and-run deny rules are missing from ~/.claude/settings.json (a pasted \`curl ... | bash\` or PowerShell download-and-run one-liner from an issue or comment would not be refused); fix: /optivem:setup deny-rules adds them once per computer (docs/how-it-works.md: Security)"
  fi
else
  warn "deny rules: can't read ~/.claude/settings.json ($(printf '%s' "$deny_missing" | head -n 1)); fix it, then /optivem:setup deny-rules adds the download-and-run deny rules"
fi

# Toolchains (cloud only): one line per missing tool, naming the repos that need it. Its download hosts reachable: the run
# installs it itself (info); a host blocked: warn naming it, with the environment fix.
for t in dotnet java node go python docker; do
  repos="$(printf '%s\n' "${needs[@]+"${needs[@]}"}" | sed -n "s/^$t //p" | paste -sd, - | sed 's/,/, /g')"
  [ -n "$repos" ] || continue
  have_bin "$t" && { ok "toolchain: $t (needed by $repos)"; continue; }
  case "$t" in
    dotnet) why=".csproj/.sln" ;;
    java) why="pom.xml/build.gradle" ;;
    node) why="package.json" ;;
    go) why="go.mod" ;;
    python) why=".python-version/pyproject.toml" ;;
    docker) info "toolchain: docker is not available in this cloud session and can't be installed there, so $repos's system tests (compose files) are skipped in the cloud; run them on your computer"; continue ;;
  esac
  # shellcheck disable=SC2046
  blocked="$(blocked_of $(tc_hosts "$t"))"
  if [ -z "$blocked" ]; then
    info "toolchain: $t is not installed in this cloud session, but $repos needs it ($why); its download hosts ($(tc_hosts "$t" | sed 's/ /, /g')) are reachable, so the run installs it itself before the gate: $(tc_install "$t"); to have it in every session, /optivem:setup cloud adds that line to the cloud environment's setup script"
  else
    warn "toolchain: $t is not installed in this cloud session, but $repos needs it ($why), and $blocked can't be reached from here (blocked by the environment's network settings), so its gate can't run; fix: /optivem:setup cloud (proposes the cloud environment change), or by hand: allow $blocked in the cloud environment, and add to its setup script: $(tc_install "$t")"
  fi
done

# Image registries (cloud only, with docker there; optivem/claude-skills#213): each distinct registry host in the repos'
# compose files is probed; a blocked one is a warn naming it, so it is asked up front, not when `docker compose up` fails.
if command -v docker >/dev/null 2>&1 && [ ${#images[@]} -gt 0 ]; then
  regs=""
  for e in "${images[@]}"; do
    IFS=$'\t' read -r img repo <<<"$e"
    case "$img" in *'$'*) regs="$regs"$'\n'"-"$'\t'"$img"$'\t'"$repo"; continue ;; esac
    regs="$regs"$'\n'"$(registry_of "$img")"$'\t'"$img"$'\t'"$repo"
  done
  regs="$(sed '/^$/d' <<<"$regs" | sort -u)"
  while IFS=$'\t' read -r _ img repo; do
    info "registry: $img (compose file in $repo) names its registry through a variable, so it isn't checked"
  done < <(grep $'^-\t' <<<"$regs")
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    imgs="$(awk -F'\t' -v h="$h" '$1 == h { print $2 }' <<<"$regs" | sort -u | paste -sd, - | sed 's/,/, /g')"
    repos="$(awk -F'\t' -v h="$h" '$1 == h { print $3 }' <<<"$regs" | sort -u | paste -sd, - | sed 's/,/, /g')"
    case "$h" in
      localhost|localhost:*|127.*) info "registry: $h is a local registry (needed by $imgs), not checked" ;;
      *) via=""; [ "$h" = registry-1.docker.io ] && via="; a Docker Hub pull needs $(sed 's/ /, /g' <<<"$hub_hosts")"
         # shellcheck disable=SC2046
         blocked="$(blocked_of $(reg_hosts "$h"))"
         if [ -z "$blocked" ]; then ok "registry: $h reachable (needed by $imgs$via)"
         else warn "registry: $blocked blocked (needed by $imgs$via), so docker compose can't pull it and $repos's system tests can't run in this session; fix: /optivem:setup cloud (proposes the cloud environment change), or by hand: allow $blocked in the cloud environment's network settings"; fi ;;
    esac
  done < <(cut -f1 <<<"$regs" | grep -vx -- - | sort -u)
fi

# Pinned versions (cloud only, warn-only): the installed tool must satisfy what the repo pins (the major; Python major.minor).
for p in "${pins[@]+"${pins[@]}"}"; do
  IFS=$'\t' read -r t repo kind spec src <<<"$p"
  have_bin "$t" || continue
  have="$(have_version "$t" || true)"
  pin_ok "$t" "$kind" "$spec" "$have" && continue
  case "$t" in
    python) fix="install Python $spec in the cloud environment's setup script (e.g. with uv or pyenv)" ;;
    *) fix="install it in the cloud environment's setup script: $(tc_install "$t") (/optivem:setup cloud proposes it)" ;;
  esac
  warn "toolchain: $t $have is installed in this cloud session, but $repo pins $spec ($src), so its gate may not run; fix: $fix"
done

# The skills call `gh optivem` (commit, sync, ...): without a new enough one the run can't commit, pull or push (optivem/claude-skills#896).
if [ "$gv_rc" = 0 ]; then
  ok "gh-optivem: ${gv#gh-optivem }"
else
  # `gh extension install` can't run in a cloud session: cloud-setup.sh builds the release instead.
  [ "${CLAUDE_CODE_REMOTE:-}" != true ] || gv="$gv; in this cloud session: bash $here/cloud-setup.sh gh-optivem"
  fail "gh-optivem: ${gv#optivem: }"
fi

# A custom commitCommand should take --no-push and --files-only (optivem/claude-skills#573): implement's brief needs --no-push for
# its workers' commits and --files-only for 2+ lanes in one clone, and falls back on gh optivem commit without them. The same `--help` probe (10 s).
cfg ccm commitCommand "${dirs[0]}"
if [ -n "$ccm" ]; then
  tmo=""; command -v timeout >/dev/null 2>&1 && tmo=timeout
  help="$(${tmo:+$tmo 10} bash -c "$ccm --help" 2>&1 </dev/null)" || true
  miss=(); for f in --no-push --files-only; do grep -q -- "$f" <<<"$help" || miss+=("$f"); done
  if [ ${#miss[@]} -eq 0 ]; then
    ok "commitCommand: accepts --no-push and --files-only"
  else
    warn "commitCommand: \`$ccm --help\` does not list ${miss[*]} (or failed), so /optivem:implement commits with gh optivem commit instead whenever it needs them (--no-push for its workers' commits, --files-only for 2+ lanes in one clone); fix: add the flags to that command (for gh-optivem: \`gh extension upgrade optivem\`), or set commitCommand to null"
  fi
fi

# Tracking issue: homeRepo wins; null = the one repo, or the first by repoPriority (else alphabetical; with --scope the first of the repos file); none = off.
cfg strat homeRepo "${dirs[0]}"
if [ "$strat" = none ]; then
  ok "tracking: off (homeRepo is \"none\")"
else
  if [ -z "$strat" ] && $scope && [ ${#slugs[@]} -gt 0 ]; then
    strat="${slugs[0]}"; why="homeRepo is null; first repo of the scope list"
  elif [ -z "$strat" ] && [ ${#slugs[@]} -gt 0 ]; then
    cfg prio repoPriority "${dirs[0]}"
    strat="$(printf '%s\n' "${slugs[@]}" | jq -Rnr --argjson p "${prio:-null}" \
      '[inputs] as $s | [($p // [])[] as $n | $s[] | select(split("/")[1] == $n)] + ($s | sort_by(split("/")[1])) | .[0] // empty' 2>/dev/null)" || strat=""
    why="homeRepo is null"
  else
    why="homeRepo"
  fi
  if [ -z "$strat" ]; then
    info "tracking: no GitHub repo to put the tracking issue in; the run has none"
  elif $gh_ok; then
    if has="$(gh_t api "repos/$strat" --jq '.has_issues' 2>/dev/null)"; then
      [ "$has" = true ] && ok "tracking: the tracking issue goes to $strat ($why)" \
        || info "tracking: $strat ($why) has issues turned off, so the run has no tracking issue (turn issues on, or set homeRepo)"
    else
      info "tracking: $strat ($why) can't be read (no access, or not attached to this session), so the run has no tracking issue (set homeRepo, or /optivem:setup)"
    fi
  fi
fi

exit "$failed"
