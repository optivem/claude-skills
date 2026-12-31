#!/usr/bin/env bash
# Tests for scripts/ux-view.js (optivem/claude-skills#1012) in a real headless browser with a fresh profile, against a
# small local app: the 390 px frame, an app that refuses to be framed, and the measurements. Needs node and Chrome,
# Edge or Chromium (OPTIVEM_BROWSER) and `timeout`; without them it says `ux-view: SKIP` (run.sh shows it as skipped, in CI as failed). Run: bash scripts/tests/ux-view.test.sh
# Covers: scripts/ux-view.js
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
browser="${OPTIVEM_BROWSER:-}"
if [ -z "$browser" ]; then
  for c in google-chrome google-chrome-stable chromium chromium-browser \
    "${PROGRAMFILES:-/none}/Google/Chrome/Application/chrome.exe" \
    "$(printenv 'ProgramFiles(x86)' || echo /none)/Microsoft/Edge/Application/msedge.exe" \
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; do
    command -v "${c//\\//}" >/dev/null 2>&1 && { browser="${c//\\//}"; break; }
  done
fi
if [ -z "$browser" ] || ! command -v node >/dev/null 2>&1 || ! command -v timeout >/dev/null 2>&1; then
  echo "ux-view: SKIP (no browser, node or timeout): nothing checked"; exit 0
fi
tmp="$(mktemp -d)"; server=""
trap '[ -z "$server" ] || kill "$server" 2>/dev/null; rm -rf "$tmp" 2>/dev/null || true' EXIT
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

cat > "$tmp/app.js" <<'APP'
const http = require('http'), fs = require('fs');
const view = fs.readFileSync(process.argv[2]);
const screen = `<meta name="viewport" content="width=device-width"><style>body{margin:0;background:#fff;font:16px sans-serif}
.wide{width:600px}.tiny{font-size:9px}.pale{color:#bbb}.hit{width:20px;height:20px}.ok{width:48px;height:48px}
#where::after{content:'desktop'}@media(max-width:400px){#where::after{content:'phone'}}</style>
<div id="where"></div><div class="wide">secretname</div><p class="tiny">secretname</p><p class="pale">secretname</p>
<button class="hit">x</button><button class="ok">ok</button>`;
const run = `<script src="/view.js"></script><script>(async () => {
  const p = await uxView.phone('/screen' + (location.search === '?later' ? '' : location.search));
  if (p.framed) {
    p.where = getComputedStyle(document.getElementById('ux-phone-frame').contentDocument.getElementById('where'), '::after').content;
    p.measure = uxView.measure('phone');
  }
  const tried = (w, v) => { try { const m = w.uxView.measure(v); return { width: m.view.width, framed: m.view.framed }; } catch (e) { return { error: e.message }; } };
  const el = () => document.getElementById('ux-phone-frame');
  if (location.search === '?later') {
    p.wrongView = tried(window, 'desktop');
    p.noView = tried(window);
    // The page in the frame, a narrow window itself, as in the popup fallback.
    await new Promise(done => { const s = el().contentDocument.createElement('script'); s.src = '/view.js'; s.onload = done; el().contentDocument.body.appendChild(s); });
    p.narrowPhone = tried(el().contentWindow, 'phone');
    p.narrowDesktop = tried(el().contentWindow, 'desktop');
    // Polled: with no timer pending, headless virtual time dumps the page before the load.
    const later = el();
    let loads = 0;
    later.addEventListener('load', () => loads++);
    later.contentWindow.location.href = '/screen?deny';
    for (let i = 0; i < 30 && !loads; i++) await new Promise(done => setTimeout(done, 100));
    p.lostPhone = tried(window, 'phone');
    p.lostDesktop = tried(window, 'desktop');
    await uxView.phone('/screen');
    p.again = tried(window, 'phone');
    uxView.close();
    p.closedFrame = !!el();
    p.closedDesktop = tried(window, 'desktop');
    p.closedPhone = tried(window, 'phone');
  }
  p.left = !!document.getElementById('ux-phone-frame');
  show(p);
})().catch(e => show({ crashed: e.message }));
function show(p) { document.body.setAttribute('data-result', encodeURIComponent(JSON.stringify(p))); }</script>`;
const s = http.createServer((q, r) => {
  const [path, mode] = q.url.split('?');
  if (path === '/view.js') { r.setHeader('content-type', 'text/javascript'); return r.end(view); }
  r.setHeader('content-type', 'text/html');
  if (path === '/screen') {
    if (mode === 'deny') r.setHeader('x-frame-options', 'DENY');
    if (mode === 'none') r.setHeader('content-security-policy', "frame-ancestors 'none'");
    if (mode === 'same') r.setHeader('x-frame-options', 'SAMEORIGIN');
    return r.end(screen);
  }
  r.end('<body><p>app</p>' + run);
}).listen(0, '127.0.0.1', () => fs.writeFileSync(process.argv[3], String(s.address().port)));
APP
node "$(native "$tmp/app.js")" "$(native "$scripts/ux-view.js")" "$(native "$tmp/port")" & server=$!
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
[ -s "$tmp/port" ] || { echo "FAIL: the test app did not start"; exit 1; }
url="http://127.0.0.1:$(cat "$tmp/port")/"

pass=0; fail=0; out=""
load() { # $1: the app's frame mode
  out="$(timeout 60 "$browser" --headless=new --disable-gpu --no-first-run --no-default-browser-check --disable-extensions \
    --window-size=1200,900 --virtual-time-budget=5000 "--user-data-dir=$(native "$tmp")/profile-$1" --dump-dom "$url?$1" 2>"$tmp/err" \
    | grep -o 'data-result="[^"]*"' | sed 's/^data-result="//; s/"$//' \
    | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>process.stdout.write(decodeURIComponent(s)))')"
  [ -n "$out" ] || out="no result: $(tail -n 3 "$tmp/err")"
}
check() { if jq -e "$2" >/dev/null 2>&1 <<<"$out"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "$out"; fi; }

load plain
check "the frame is 390 px wide in a wider window" '.framed and .width == 390'
check "the app's phone layout applies in the frame" '.where == "\"phone\""'
check "overflow measured" '.measure.overflow.page == 210 and (.measure.overflow.elements.first[0].el == "div.wide")'
check "small tap target listed, a 48 px one not" '.measure.smallTargets.total == 1 and .measure.smallTargets.first[0].under24'
check "small text measured" '.measure.smallText.first == [{el: "p.tiny", px: 9}]'
check "low contrast measured" '.measure.lowContrast.first[0] | .el == "p.pale" and .ratio < 2 and .need == 4.5'
check "no text of the screen in the measurements" '.measure | tostring | contains("secretname") | not'
load later
check "a frame open and the desktop view expected: an error" '.wrongView.error | test("close")'
check "no view named: an error" '.noView.error | test("phone.*desktop")'
check "a narrow window without a frame is a phone view" '.narrowPhone == {width: 390, framed: false}'
check "a narrow window is not a desktop view" '.narrowDesktop.error | test("not a desktop view")'
check "a later refused load: the reason, never the tab numbers" '(.lostPhone.error | test("refuses to be framed")) and (.lostDesktop.error | test("refuses to be framed"))'
check "phone() again measures again" '.again == {width: 390, framed: true}'
check "close(): no frame, the tab is measured" '(.closedFrame | not) and .closedDesktop.framed == false and .closedDesktop.width >= 1024'
check "closed and the phone view expected: an error" '.closedPhone.error | test("phone")'
load same
check "X-Frame-Options SAMEORIGIN: framed" '.framed'
for m in deny none; do
  load "$m"
  check "refused framing ($m) is said, no frame left" '(.framed | not) and (.reason | test("refuses to be framed")) and (.left | not)'
done

echo "ux-view: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
