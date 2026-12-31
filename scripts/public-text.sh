# The check every script runs before it writes issue text to GitHub (optivem/claude-skills#973): text going into a
# public repo must not name a private repo of the logged-in account. Source it after lib.sh, don't run it.
#
#   check_public_text <owner/repo> <settings dir> <label> <text> [<label> <text>]...
#
# <owner/repo> is where the text goes, <settings dir> the repo whose namedPrivateRepos and homeRepo settings apply (those
# repos may be named), <label> what the text is (title, body, comment), for the message. Returns 0 when it may be
# written, 1 when a line names a private repo (each such line is printed with the name found). A visibility or setting
# it can't read refuses the write: it exits through `die`, never "public" or "no private repos".
# Named: `owner/repo` as a whole token (also inside a github.com URL, before `#N` or in `_underscore italics_`) and
# `repo#N`, never a bare word.
# No `gh` call when the text holds neither form; a private target needs only its own visibility read; the account's
# private repos are listed once per run of a script.
public_text_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
public_text_names="" public_text_listed=0
check_public_text() {
  local target="$1" dir="$2" i vis out allow home hits any=0 ref_like='[A-Za-z0-9_.-]/[A-Za-z0-9_.-]|[A-Za-z0-9_.-]#[0-9]'
  shift 2
  local parts=("$@")
  for ((i = 1; i < ${#parts[@]}; i += 2)); do
    if [[ "${parts[i]}" =~ $ref_like ]]; then any=1; fi
  done
  [ "$any" = 1 ] || return 0

  vis="$(ghs api "repos/$target" --jq .visibility)" \
    || die "not written to $target: could not read whether it is public (gh api repos/$target); check gh auth and the repo name, then retry"
  case "$vis" in
    private) return 0 ;;
    public|internal) ;;
    *) die "not written to $target: gh api repos/$target gave no known visibility ('$vis'); check gh auth and the repo name, then retry" ;;
  esac

  if [ "$public_text_listed" = 0 ]; then
    # ghs: a session that refuses this path exits 5 with its own message; die keeps that code.
    out="$(ghs api --paginate "user/repos?visibility=private&per_page=100" --jq '.[].full_name')" \
      || die "not written to $target: could not list the account's private repos (gh api user/repos, the error is above); check gh auth status, then retry"
    public_text_names="${out//$'\r'/}" public_text_listed=1
  fi

  # An `if`, not `|| die`: jq exits 5 on text that is no JSON, which die reads as the session block.
  if ! { allow="$(bash "$public_text_here/config.sh" --get namedPrivateRepos "$dir")" \
    && jq -e 'type == "array" and all(type == "string")' <<<"${allow:-[]}" >/dev/null 2>&1; }; then
    die "not written to $target: could not read the namedPrivateRepos setting (an array of owner/repo); fix it in the settings file, or run /optivem:setup"
  fi
  allow="$(jq -r 'join(" ")' <<<"${allow:-[]}" | tr -d '\r')"
  home="$(bash "$public_text_here/config.sh" --get homeRepo "$dir")" \
    || die "not written to $target: could not read the homeRepo setting; fix the settings file, or run /optivem:setup"

  local found=0
  for ((i = 0; i < ${#parts[@]}; i += 2)); do
    hits="$(awk -v label="${parts[i]}" -v target="$target" -v allow="$allow $home" '
      # does the repo name end where the match does? (a full stop ends a sentence, `.git` a clone URL)
      function ends(rest) { return rest ~ /^\.git([^A-Za-z0-9_-]|$)/ || (rest !~ /^\.[A-Za-z0-9_-]/ && rest !~ /^[A-Za-z0-9_-]/) }
      function names(line, n, bare,   from, p, i, before, rest) {
        from = 1
        while ((p = index(substr(line, from), n)) > 0) {
          i = from + p - 1
          # `_` around a name is italics; inside a longer name (`my_owner/repo`, `repo_x`) it is part of that name
          before = substr(line, 1, i - 1); sub(/_+$/, "", before); before = substr(before, length(before), 1)
          rest = substr(line, i + length(n)); sub(/^_+/, "", rest)
          if (bare) { if (before !~ /[A-Za-z0-9_.\/-]/ && rest ~ /^#[0-9]/) return i }
          else if (before !~ /[A-Za-z0-9_.-]/ && ends(rest)) return i
          from = i + 1
        }
        return 0
      }
      BEGIN { k = split(tolower(allow), a, " "); for (j = 1; j <= k; j++) ok[a[j]] = 1
              own = tolower(target); sub(/^.*\//, "", own) }
      FILENAME == ARGV[1] { n = tolower($0); if (n != "" && !(n in ok)) priv[n] = 1; next }
      {
        sub(/\r$/, ""); low = tolower($0); split("", said)
        for (n in priv) {
          short = n; sub(/^.*\//, "", short)
          if ((i = names(low, n, 0))) found = substr($0, i, length(n))
          else if (short != own && (i = names(low, short, 1))) found = substr($0, i, length(short))
          else continue
          if (tolower(found) in said) continue
          said[tolower(found)] = 1
          printf "optivem: not written: %s is public and %s line %d names the private repo %s: %s\n", target, label, FNR, found, $0
        }
      }' <(printf '%s\n' "$public_text_names") <(printf '%s\n' "${parts[i+1]}"))" \
      || die "not written to $target: could not search the text for private repo names (awk failed)"
    [ -z "$hits" ] || { echo "$hits" >&2; found=1; }
  done
  [ "$found" = 0 ] && return 0
  echo "optivem: write \"a run in a private repo\" instead, or add the repo to the namedPrivateRepos setting if it may be named there" >&2
  return 1
}
