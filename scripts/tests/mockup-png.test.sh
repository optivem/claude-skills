#!/usr/bin/env bash
# Tests for mockup-png.sh (optivem/claude-skills#1013): the browser's arguments, the wrapper it renders, a missing
# browser, a failed, hanging or empty render, the discovery per system, and on/off/status, with the browser and uname
# stubbed. Then real renders with the installed Chrome or Edge (SKIP, said, when there is none). Run: bash scripts/tests/mockup-png.test.sh
set -uo pipefail
scripts="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok() { if [ "$2" -eq 0 ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL: %s\n%s\n' "$1" "${out:-}"; fi; }
bin="$tmp/bin"; mkdir -p "$bin" "$tmp/p"
export OPTIVEM_MOBILE_REVIEW_FILE="$tmp/state/mode" BROWSER_ARGS="$tmp/args" WRAPPER="$tmp/wrapper"
# A browser that records its arguments and the wrapper, and answers as STUB says.
cat > "$bin/browser" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$BROWSER_ARGS"
for a in "$@"; do url="$a"; done
f="${url#file://}"; case "$f" in /[A-Za-z]:*) f="${f#/}" ;; esac
cp "$f" "$WRAPPER"
case "${STUB:-}" in
  fail) echo "boom" >&2; exit 7 ;;
  hang) exec sleep 30 ;;
  error) echo '<body data-mockup-error="the page is blank">'; exit 0 ;;
  noheight) echo '<body>'; exit 0 ;;
esac
for a in "$@"; do
  case "$a" in
    --dump-dom) echo "<body data-mockup-height=\"${HEIGHT:-600}\">" ;;
    --screenshot=*) [ "${STUB:-}" = empty ] || printf '\211PNG\r\n' > "${a#--screenshot=}" ;;
  esac
done
STUB
chmod +x "$bin/browser"
export OPTIVEM_BROWSER="$bin/browser"
run() { : > "$BROWSER_ARGS"; out="$(bash "$scripts/mockup-png.sh" "$@" 2>&1)"; rc=$?; }
has() { grep -qF -- "$1" <<<"$out"; }
arg() { grep -qxF -- "$1" "$BROWSER_ARGS"; }

page="$tmp/p/a page.html"; png="$tmp/p/a.png"
printf 'p { color: red }\n' > "$tmp/p/s.css"
printf '<link rel="stylesheet" href="s.css?v=1"><!-- <link rel="stylesheet" href="old.css"> -->\n<p>hi</p>\n' > "$page"
printf 'Mockup 1 of 2 <ticket> & "why"\n' > "$tmp/p/note.txt"

run render "$page" "$png" --note "$tmp/p/note.txt" --only '.decision'
ok "render: exit 0, picture written and reported" "$([ "$rc" -eq 0 ] && [ -s "$png" ] && has "picture: $png (1000x1200)"; echo $?)"
ok "headless, fresh profile, scale and window size" "$(arg --headless=new && grep -q '^--user-data-dir=.*/profile$' "$BROWSER_ARGS" && arg --force-device-scale-factor=2 && arg --window-size=500,600; echo $?)"
ok "wrapper: the page in a 390 px frame, note escaped, --only passed" "$(grep -q 'width: 390px' "$WRAPPER" && grep -q 'a%20page.html"' "$WRAPPER" && grep -qF 'Mockup 1 of 2 &lt;ticket&gt; &amp; &quot;why&quot;' "$WRAPPER" && grep -qF 'data-only=".decision"' "$WRAPPER"; echo $?)"

for s in fail:'the browser failed (exit 7' error:'the page is blank' noheight:'no page height' empty:'wrote no picture'; do
  echo old > "$png"; STUB="${s%%:*}" run render "$page" "$png"
  ok "${s%%:*} render: exit 1, said, no picture left" "$([ "$rc" -eq 1 ] && has "${s#*:}" && [ ! -e "$png" ]; echo $?)"
done
STUB=hang MOCKUP_PNG_TIMEOUT=1 run render "$page" "$png"
ok "hanging browser: stopped at the limit" "$([ "$rc" -eq 1 ] && has 'did not finish in 1s' && [ ! -e "$png" ]; echo $?)"
HEIGHT=9000 run render "$page" "$png"
ok "too high: exit 1" "$([ "$rc" -eq 1 ] && has 'at most 8000'; echo $?)"

printf '<link href="gone.css" rel="stylesheet">\n<p>hi</p>\n' > "$tmp/p/nocss.html"
run render "$tmp/p/nocss.html" "$png"
ok "missing stylesheet: exit 1, named, browser not run" "$([ "$rc" -eq 1 ] && has 'gone.css' && [ ! -s "$BROWSER_ARGS" ]; echo $?)"
run render "$tmp/p/none.html" "$png"
ok "missing page: exit 1" "$([ "$rc" -eq 1 ] && has 'no such page'; echo $?)"
run render "$page"
ok "no output file: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"
run bogus
ok "unknown command: exit 2" "$([ "$rc" -eq 2 ]; echo $?)"

OPTIVEM_BROWSER="$tmp/nothing" run render "$page" "$png"
ok "OPTIVEM_BROWSER not a program: exit 3, named" "$([ "$rc" -eq 3 ] && has "$tmp/nothing"; echo $?)"
printf '#!/usr/bin/env bash\necho "${UNAME:-SunOS}"\n' > "$bin/uname"; chmod +x "$bin/uname"
OPTIVEM_BROWSER="" PATH="$bin:$PATH" run render "$page" "$png"
ok "no browser: exit 3, the fix said" "$([ "$rc" -eq 3 ] && has 'install Chrome or Edge, or set OPTIVEM_BROWSER'; echo $?)"
# Windows: found under the Program Files folders.
edge="$tmp/pf86/Microsoft/Edge/Application/msedge.exe"; mkdir -p "$(dirname "$edge")"; cp "$bin/browser" "$edge"
out="$(env "ProgramFiles(x86)=$tmp/pf86" PROGRAMFILES="$tmp/none" LOCALAPPDATA="$tmp/none" OPTIVEM_BROWSER= UNAME=MINGW64_NT PATH="$bin:$PATH" bash "$scripts/mockup-png.sh" render "$page" "$png" 2>&1)"; rc=$?
ok "windows: Edge under Program Files (x86)" "$([ "$rc" -eq 0 ] && [ -s "$png" ]; echo $?)"
# Linux: found on PATH.
cp "$bin/browser" "$bin/google-chrome"; rm -f "$png"
OPTIVEM_BROWSER="" UNAME=Linux PATH="$bin:$PATH" run render "$page" "$png"
ok "linux: google-chrome on PATH" "$([ "$rc" -eq 0 ] && [ -s "$png" ]; echo $?)"

run status; ok "off at first" "$([ "$rc" -eq 0 ] && has 'mobile review: off'; echo $?)"
run on; run status; ok "on is remembered" "$([ "$rc" -eq 0 ] && has 'mobile review: on'; echo $?)"
run off; run status; ok "off again" "$([ "$rc" -eq 0 ] && has 'mobile review: off'; echo $?)"

# The skill's description is loaded into every session.
d="$(sed -n 's/^description: //p' "$scripts/../skills/issues/mobile-review/SKILL.md" | tr -d '\r')"
out="${#d} characters"
ok "description: 250 characters or less, names the phrase" "$([ "${#d}" -le 250 ] && grep -q 'I am on my phone' <<<"$d"; echo $?)"

# Real renders, with the installed browser (the optivem/claude-skills#1013 review): the test page measures itself inside
# the finished frame and writes what it sees on the wrapper, which a pass-through browser keeps.
eval "$(sed -n '/^find_browser() {/,/^}/p' "$scripts/mockup-png.sh")"
if ! real="$(OPTIVEM_BROWSER='' find_browser)"; then
  echo "mockup-png: SKIP the real renders: no Chrome or Edge on this computer"
else
  cat > "$bin/real" <<'PASS'
#!/usr/bin/env bash
out="$("$REAL" "$@")"; rc=$?
printf '%s\n' "$out" >> "$DOM"; printf '%s\n' "$out"
exit $rc
PASS
  chmod +x "$bin/real"
  export REAL="$real" DOM="$tmp/dom" OPTIVEM_BROWSER="$bin/real"
  render() { : > "$DOM"; run render "$@"; seen="$(grep -o 'data-test="[^"]*"' "$DOM" | tail -n 1)"; out="$out"$'\n'"$seen"; }
  val() { sed -n "s/.*[\" ]$1=\([^ \";]*\).*/\1/p" <<<"$seen"; }
  height() { echo $(( $(od -An -j20 -N4 -tu1 "$png" | awk '{ print ($1*16777216 + $2*65536 + $3*256 + $4) }') / 2 )); }
  cat > "$tmp/p/vh.html" <<'HTML'
<!doctype html><meta charset="utf-8"><style>body{margin:0;font:16px sans-serif} td{border:1px solid #999;padding:4px}</style>
<div id="tall" style="min-height:100vh">A tall first block</div>
<div id="form" style="height:500px"><p>Nickname</p><input data-new="optional nickname">
<table><tr><td id="a">one</td></tr><tr data-new="added row"><td id="b">two</td></tr></table>
<p data-new="new hint">A hint</p></div>
<p id="last">The last line</p>
<script>
setInterval(function () {
  var box = function (s) { return document.querySelector(s).getBoundingClientRect(); };
  var labels = Array.prototype.map.call(parent.document.querySelectorAll('.new-label'), function (e) { return e.textContent.replace(/ /g, '_'); });
  parent.document.body.setAttribute('data-test', ' last=' + Math.ceil(box('#last').bottom) + ' view=' + innerHeight +
    ' tall=' + Math.round(box('#tall').height) + ' samecolumn=' + (box('#a').left === box('#b').left) + ' labels=' + labels.join(','));
}, 100);
</script>
HTML
  render "$tmp/p/vh.html" "$png"
  full=0; [ ! -s "$png" ] || full="$(height)"
  ok "real: a 100vh block keeps the phone's height and the last element is inside the picture" \
    "$([ "$rc" -eq 0 ] && [ "$(val tall)" = 844 ] && [ "$(val last)" -le "$(val view)" ] && [ "$(val view)" -gt 1344 ] && [ $((full * 390)) -ge $(( $(val view) * 500 )) ]; echo $?)"
  ok "real: input and table row have their label, the row's column is not moved" \
    "$(grep -q 'optional_nickname' <<<"$(val labels)" && grep -q 'added_row' <<<"$(val labels)" && [ "$(val samecolumn)" = true ]; echo $?)"
  render "$tmp/p/vh.html" "$png" --only '#form'
  ok "real: --only shows that element alone, with its labels" \
    "$([ "$rc" -eq 0 ] && [ "$(height)" -lt 900 ] && grep -q 'optional_nickname' <<<"$(val labels)"; echo $?)"
  printf '<div></div>\n' > "$tmp/p/blank.html"
  render "$tmp/p/blank.html" "$png"
  ok "real: a blank page is refused" "$([ "$rc" -eq 1 ] && has 'the page is blank' && [ ! -e "$png" ]; echo $?)"
  printf '<div style="width:600px">wide</div>\n' > "$tmp/p/wide.html"
  render "$tmp/p/wide.html" "$png"
  ok "real: a page wider than a phone is refused" "$([ "$rc" -eq 1 ] && has 'px wide' && [ ! -e "$png" ]; echo $?)"
  printf '<div style="height:100vh;overflow:auto"><div style="height:2000px">long</div></div>\n' > "$tmp/p/scroll.html"
  render "$tmp/p/scroll.html" "$png"
  ok "real: content left in a scrolling box is an error, not a picture" "$([ "$rc" -eq 1 ] && has 'cut off' && [ ! -e "$png" ]; echo $?)"
  printf '<div style="overflow-x:auto"><div style="width:700px">a wide table</div></div>\n' > "$tmp/p/side.html"
  render "$tmp/p/side.html" "$png"
  ok "real: a box that scrolls sideways is an error, not a picture" "$([ "$rc" -eq 1 ] && has 'cut off' && [ ! -e "$png" ]; echo $?)"
  printf '<!doctype html><style>html{overflow:hidden}body{height:300px;overflow:auto}</style><div style="height:2000px">long</div>\n' > "$tmp/p/body.html"
  render "$tmp/p/body.html" "$png"
  ok "real: a page body that scrolls inside itself is an error, not a picture" "$([ "$rc" -eq 1 ] && has 'cut off' && [ ! -e "$png" ]; echo $?)"
  printf '<style>#x::after{content:"";display:block;height:100vh}</style><div id="x">top</div><p>end</p>\n' > "$tmp/p/grow.html"
  render "$tmp/p/grow.html" "$png"
  ok "real: a page that keeps growing with the frame is an error, not a picture" "$([ "$rc" -eq 1 ] && has 'cut off' && [ ! -e "$png" ]; echo $?)"
fi

echo "mockup-png: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
