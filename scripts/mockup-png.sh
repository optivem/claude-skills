#!/usr/bin/env bash
# One mockup page as one phone-width PNG, and whether mobile review is on (optivem/claude-skills#1013).
#
# Usage: mockup-png.sh render <page.html> <out.png> [--note <text file>] [--only <css selector>]
#          --note  plain text shown above the page, in the picture
#          --only  show only this element of the page (one decision of a decisions page)
#          An element with data-new="<reason>" gets a frame and that reason: above its text, or, where that would change
#          the layout (a field, an image, a table row, an inline or flex element), a number on it and the reason listed
#          above the page. The page is laid out as on a 390 x 844 CSS px phone (vh sizes stay those of 844 px, however
#          long the page is) and written 1000 px wide. Content that would be cut off (a box that scrolls inside itself,
#          a page that grows with its frame) is an error. Prints `picture: <out.png> (<w>x<h>)`. An older <out.png> is
#          removed first.
#        mockup-png.sh on | off | status
#          set or read the mode, kept in ~/.claude/optivem-mobile-review (OPTIVEM_MOBILE_REVIEW_FILE overrides it)
#          until `off`; each prints `mobile review: on` or `mobile review: off`.
# Browser: OPTIVEM_BROWSER, else the installed Chrome, Edge or Chromium (Windows, macOS, Linux), headless, with a
# fresh temporary profile. MOCKUP_PNG_TIMEOUT: seconds per browser run (default 60).
# Exit codes: 0 ok, 1 the render failed (no picture written), 2 bad arguments, 3 no browser.
set -euo pipefail
phone=390; screen=844; window=500; scale=2; max_height=8000
state="${OPTIVEM_MOBILE_REVIEW_FILE:-$HOME/.claude/optivem-mobile-review}"
usage() { sed -n '4,17p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
die() { echo "mockup-png.sh: $*" >&2; exit 1; }
mode() { if [ -f "$state" ]; then echo "mobile review: on"; else echo "mobile review: off"; fi; }

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  on) [ $# -eq 0 ] || usage; mkdir -p "$(dirname "$state")"; date +%Y-%m-%d > "$state"; mode; exit 0 ;;
  off) [ $# -eq 0 ] || usage; rm -f "$state"; mode; exit 0 ;;
  status) [ $# -eq 0 ] || usage; mode; exit 0 ;;
  render) ;;
  *) usage ;;
esac

page=""; out=""; note=""; only=""
while [ $# -gt 0 ]; do
  case "$1" in
    --note) [ $# -ge 2 ] || usage; note="$2"; shift 2 ;;
    --only) [ $# -ge 2 ] || usage; only="$2"; shift 2 ;;
    --*) usage ;;
    *) if [ -z "$page" ]; then page="$1"; elif [ -z "$out" ]; then out="$1"; else usage; fi; shift ;;
  esac
done
[ -n "$page" ] && [ -n "$out" ] || usage
limit="${MOCKUP_PNG_TIMEOUT:-60}"
[[ "$limit" =~ ^[1-9][0-9]*$ ]] || { echo "mockup-png.sh: MOCKUP_PNG_TIMEOUT '$limit' is not a number of seconds" >&2; exit 2; }
rm -f "$out"
[ -f "$page" ] || die "no such page: $page"
[ -z "$note" ] || [ -f "$note" ] || die "no such note file: $note"
[ -d "$(dirname "$out")" ] || die "no such folder for the picture: $(dirname "$out")"

# A missing local stylesheet would give an unstyled picture, and the browser doesn't say so for a file: page.
stylesheets() {
  tr '\r\n' '  ' < "$page" \
    | awk '{ while ((i = index($0, "<!--"))) { r = substr($0, i + 4); j = index(r, "-->"); $0 = substr($0, 1, i - 1) (j ? substr(r, j + 3) : "") } print }' \
    | grep -oiE '<link[^>]*>' | grep -iE "rel=[\"']?stylesheet" \
    | sed -nE "s/.*[[:space:]][Hh][Rr][Ee][Ff]=(\"([^\"]*)\"|'([^']*)'|([^[:space:]\"'>]+)).*/\2\3\4/p" || true
}
while IFS= read -r href; do
  case "$href" in ''|http:*|https:*|//*|data:*) continue ;; file://*) href="${href#file://}" ;; esac
  file="${href%%\?*}"; file="${file%%#*}"; file="${file//%20/ }"
  case "$file" in /*|[A-Za-z]:*) ;; *) file="$(dirname "$page")/$file" ;; esac
  [ -s "$file" ] || die "a stylesheet is missing or empty: $href (in $page); no picture written"
done <<<"$(stylesheets)"

find_browser() {
  local c d x86
  if [ -n "${OPTIVEM_BROWSER:-}" ]; then
    command -v "$OPTIVEM_BROWSER" >/dev/null 2>&1 || return 1
    echo "$OPTIVEM_BROWSER"; return
  fi
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
      x86="$(printenv 'ProgramFiles(x86)' || true)"
      for d in "${PROGRAMFILES:-}" "$x86" "${LOCALAPPDATA:-}"; do
        [ -n "$d" ] || continue
        d="${d//\\//}"
        for c in "$d/Google/Chrome/Application/chrome.exe" "$d/Microsoft/Edge/Application/msedge.exe"; do
          [ ! -f "$c" ] || { echo "$c"; return; }
        done
      done ;;
    Darwin)
      for d in /Applications "$HOME/Applications"; do
        for c in "Google Chrome" "Microsoft Edge" "Chromium"; do
          [ ! -x "$d/$c.app/Contents/MacOS/$c" ] || { echo "$d/$c.app/Contents/MacOS/$c"; return; }
        done
      done ;;
    Linux)
      for c in google-chrome google-chrome-stable microsoft-edge microsoft-edge-stable chromium chromium-browser; do
        ! command -v "$c" >/dev/null 2>&1 || { command -v "$c"; return; }
      done ;;
  esac
  return 1
}
browser="$(find_browser)" || {
  echo "mockup-png.sh: no browser to render with${OPTIVEM_BROWSER:+ (OPTIVEM_BROWSER '$OPTIVEM_BROWSER' is not a program)}: install Chrome or Edge, or set OPTIVEM_BROWSER to its program" >&2
  exit 3
}

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp" 2>/dev/null || true' EXIT
# The path as the browser reads it (a Windows browser knows no /c/...).
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }
file_url() {
  local p; p="$(native "$1")"
  p="${p//%/%25}"; p="${p// /%20}"; p="${p//#/%23}"; p="${p//\?/%3F}"; p="${p//\"/%22}"; p="${p//&/%26}"
  case "$p" in /*) printf 'file://%s' "$p" ;; *) printf 'file:///%s' "$p" ;; esac
}
html() { sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g'; }
abs="$(cd "$(dirname "$page")" && pwd)/$(basename "$page")"

# A wrapper around the page: the note, then the page in a frame of phone width, scaled up to the window (a headless
# window can't be as narrow as a phone). Its script writes the picture's height, or what is wrong, on <body>.
{
  cat <<HTML
<!doctype html>
<html><head><meta charset="utf-8">
<style>
  html, body { margin: 0; padding: 0; background: #fff; width: ${window}px; overflow: hidden; }
  #note { padding: 16px; font: 17px/1.45 system-ui, sans-serif; color: #1f2328; background: #fff8c5; white-space: pre-wrap; overflow-wrap: anywhere; }
  #note:empty { display: none; }
  #frame { width: ${window}px; overflow: hidden; position: relative; }
  #legend { padding: 4px 16px; font: 600 15px/1.5 system-ui, sans-serif; color: #fff; background: #bc4c00; overflow-wrap: anywhere; }
  #legend:empty { display: none; }
  .new-mark { position: absolute; min-width: 22px; height: 22px; border-radius: 11px; font: 700 13px/22px system-ui, sans-serif; text-align: center; color: #fff; background: #bc4c00; }
  iframe { border: 0; display: block; width: ${phone}px; height: ${screen}px; transform-origin: 0 0; }
</style></head>
HTML
  printf '<body data-only="%s">\n<div id="all"><div id="note">' "$(printf '%s' "$only" | html)"
  [ -z "$note" ] || tr -d '\r' < "$note" | html
  printf '</div>\n<div id="legend"></div>\n<div id="frame">'
  cat <<HTML
<script>
var PHONE = ${phone}, SCREEN = ${screen}, ZOOM = ${window} / ${phone};
// What a vh size can reach; a label needs the ::before box of a plain block.
var SIZES = ['width', 'height', 'min-height', 'max-height', 'margin-top', 'margin-bottom', 'padding-top', 'padding-bottom', 'font-size', 'line-height', 'flex-basis', 'row-gap'];
var BLOCKS = ' block list-item table-cell table-caption ', REPLACED = ' input img select textarea video canvas svg iframe hr object embed ';
function fail(m) { document.body.setAttribute('data-mockup-error', m); }
function ready(f) {
  try {
    var d = f.contentDocument;
    if (!d || !d.body) return fail('the page did not load');
    var style = d.createElement('style');
    style.textContent = '[data-new]{outline:3px solid #bc4c00!important;outline-offset:2px}' +
      '[data-mockup-flow]::before{content:"New: " attr(data-new);display:block;font:600 13px/1.4 system-ui,sans-serif;color:#fff;background:#bc4c00;padding:2px 8px;white-space:normal}' +
      '*,*::before,*::after{transition:none!important}';
    d.head.appendChild(style);
    var only = document.body.getAttribute('data-only');
    if (only) {
      var e = d.querySelector(only);
      if (!e) return fail('nothing on the page matches --only ' + only);
      for (var n = e; n && n !== d.body; n = n.parentElement) {
        Array.prototype.forEach.call(n.parentElement.children, function (s) { if (s !== n) { s.style.setProperty('display', 'none', 'important'); s.setAttribute('data-mockup-out', ''); } });
      }
      d.body.style.paddingBottom = '16px';
    }
    if (!d.body.innerText.trim() && !d.body.querySelector('img,svg,canvas,input,button,select,textarea,video')) return fail('the page is blank');
    var root = d.documentElement;
    if (root.scrollWidth > PHONE + 1) return fail('the page is ' + root.scrollWidth + ' px wide, more than the ' + PHONE + ' px of a phone');
    var w = f.contentWindow, news = Array.prototype.slice.call(d.querySelectorAll('[data-new]'));
    news.forEach(function (e) {
      if (BLOCKS.indexOf(' ' + w.getComputedStyle(e).display + ' ') >= 0 && REPLACED.indexOf(' ' + e.tagName.toLowerCase() + ' ') < 0) e.setAttribute('data-mockup-flow', '');
    });
    // Keep every vh size at the phone's: what changes in a taller frame is pinned to its value on the phone.
    var all = [root, d.body].concat(Array.prototype.slice.call(d.body.querySelectorAll('*')));
    function sizes(e) { var c = w.getComputedStyle(e); return SIZES.map(function (p) { return c.getPropertyValue(p); }); }
    function frame(px) { f.style.height = px + 'px'; return root.scrollHeight; }
    frame(SCREEN);
    var before = all.map(sizes), pins = [];
    frame(SCREEN + 1000);
    all.forEach(function (e, i) {
      sizes(e).forEach(function (v, k) { if (v !== before[i][k]) pins.push([e, SIZES[k], before[i][k]]); });
    });
    pins.forEach(function (p) { p[0].style.setProperty(p[1], p[2], 'important'); });
    var h = frame(SCREEN);
    if (h <= SCREEN) h = Math.ceil(root.getBoundingClientRect().height);
    if (frame(h) > h + 1) h = frame(h);
    if (frame(h) > h + 1) return fail('content would be cut off: the page grows with its frame (a vh size that cannot be held, e.g. on ::before or ::after)');
    var pinned = pins.map(function (p) { return p[0]; });
    // The page body scrolls inside itself only when <html> has an overflow of its own: otherwise it is the window's.
    for (var i = w.getComputedStyle(root).overflowY === 'visible' ? 2 : 1; i < all.length; i++) {
      var c = w.getComputedStyle(all[i]), held = pinned.indexOf(all[i]) >= 0;
      var clips = function (o) { return o === 'auto' || o === 'scroll' || ((o === 'hidden' || o === 'clip') && held); };
      if ((clips(c.overflowY) && all[i].clientHeight > 0 && all[i].scrollHeight > all[i].clientHeight + 1) ||
          ((c.overflowX === 'auto' || c.overflowX === 'scroll') && all[i].clientWidth > 0 && all[i].scrollWidth > all[i].clientWidth + 1)) {
        return fail('content would be cut off: a ' + all[i].tagName.toLowerCase() + ' element scrolls or clips inside itself');
      }
    }
    // The labels that have no place in the page: drawn over it, so the layout stays as it is.
    var number = 0;
    news.forEach(function (e) {
      if (e.hasAttribute('data-mockup-flow') || e.closest('[data-mockup-out]')) return;
      var r = e.getBoundingClientRect(), shown = r.width > 0 && r.height > 0;
      var line = document.createElement('div');
      line.className = 'new-label';
      line.textContent = (shown ? ++number + ' ' : '') + 'New: ' + e.getAttribute('data-new') + (shown ? '' : ' (not visible in the picture)');
      document.getElementById('legend').appendChild(line);
      if (!shown) return;
      var mark = document.createElement('div');
      mark.className = 'new-mark';
      mark.textContent = number;
      mark.style.left = Math.max(0, Math.min(r.right * ZOOM - 11, ${window} - 22)) + 'px';
      mark.style.top = Math.max(0, r.top * ZOOM - 11) + 'px';
      f.parentElement.appendChild(mark);
    });
    f.style.transform = 'scale(' + ZOOM + ')';
    f.parentElement.style.height = Math.ceil(h * ZOOM) + 'px';
    document.body.setAttribute('data-mockup-height', Math.ceil(document.getElementById('all').getBoundingClientRect().height));
  } catch (x) { fail('' + x); }
}
</script>
HTML
  printf '<iframe onload="ready(this)" src="%s"></iframe></div></div>\n</body></html>\n' "$(file_url "$abs")"
} > "$tmp/wrapper.html"

# One headless run of the browser, stopped after the time limit; its stdout is left in $tmp/out.
run_browser() {
  local pid ticks=0 rc=0
  "$browser" --headless=new --disable-gpu --hide-scrollbars --no-first-run --no-default-browser-check \
    --disable-extensions --allow-file-access-from-files --virtual-time-budget=5000 \
    "--user-data-dir=$(native "$tmp")/profile" "$@" "$(file_url "$tmp/wrapper.html")" >"$tmp/out" 2>"$tmp/err" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$ticks" -ge $((limit * 5)) ]; then
      kill "$pid" 2>/dev/null || true; sleep 1; kill -9 "$pid" 2>/dev/null || true
      die "the browser did not finish in ${limit}s ($browser); no picture written"
    fi
    sleep 0.2; ticks=$((ticks + 1))
  done
  wait "$pid" || rc=$?
  [ "$rc" -eq 0 ] || die "the browser failed (exit $rc, $browser): $(tail -n 3 "$tmp/err"); no picture written"
}

run_browser "--window-size=$window,900" --dump-dom
error="$(grep -o 'data-mockup-error="[^"]*"' "$tmp/out" | head -n1 | sed 's/^[^"]*"//; s/"$//' || true)"
[ -z "$error" ] || die "$error; no picture written"
height="$(grep -o 'data-mockup-height="[0-9]*"' "$tmp/out" | head -n1 | tr -dc '0-9' || true)"
[ -n "$height" ] && [ "$height" -gt 0 ] || die "the browser gave no page height ($browser): $(tail -n 3 "$tmp/err"); no picture written"
[ "$height" -le "$max_height" ] || die "the picture would be $height px high (at most $max_height): show one part with --only; no picture written"

run_browser "--window-size=$window,$height" "--force-device-scale-factor=$scale" "--screenshot=$(native "$tmp")/shot.png"
[ -s "$tmp/shot.png" ] && [ "$(head -c 4 "$tmp/shot.png" | tail -c 3)" = PNG ] || die "the browser wrote no picture ($browser): $(tail -n 3 "$tmp/err")"
mv "$tmp/shot.png" "$out"
echo "picture: $out ($((window * scale))x$((height * scale)))"
