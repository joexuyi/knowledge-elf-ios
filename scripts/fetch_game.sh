#!/bin/sh
# Fetch the complete 《知识精灵大冒险 2.8》 web game from its origin
# site into KnowledgeElf/Resources/game/ at build time. The game
# files are NOT committed to this repository; CI runs this script
# before xcodebuild (mirrored by .github/workflows/build-ipa.yml),
# and it can also be run locally to populate a working copy.
#
# Origin: http://47.105.55.25/game2/ (author: 抖音 ZUOYOUBF @伴你佐佑,
# free sharing, no resale). Game version: 2.8 (page title).
# Build #7: game 2.4 -> 2.8; question bank (2608) and audio (1047)
# counts verified unchanged against the new source, and all patch
# anchors (unlock, dpad html, dpad binding) re-verified to occur
# exactly once in the 2.8 js/main.js before pushing.
#
# The fetch is verified, and the build FAILS if verification fails:
# - every css/js file referenced by index.html must download
# - data/questions.json must parse and contain exactly 2608 questions
# - the speech audio list parsed out of js/voices.js must contain
#   exactly 1047 unique mp3 files, all downloaded and non-empty
# - after the fetch, js/main.js is patched to drop the fan-code
#   unlock gate (Joe asked for it removed in build #2): the anchor
#   "S.version=2;" must occur exactly once and is replaced with
#   "S.version=2;S.fanUnlocked=true;", then the patch is grep-verified
# - build #3 patches, same guarded style: js/main.js gets an
#   emulator-style one-piece cross pad (container-level pointer
#   handling, slide to steer) in place of the four separate dpad
#   buttons, and css/game.css gets an appended style block with the
#   pad styling plus a landscape field-mode layout (controls
#   overlaid on the stage corners); every anchor must hit exactly
#   once or the build fails
# - build #4 extends that appended css block: landscape start
#   screen fit (the #intro column was ~100vh tall and overflowed
#   top and bottom on landscape phones) and a narrower landscape
#   console for battle/question screens (their column also added
#   up past the 98vh console height)
# - build #5 reworks the landscape field-mode rules in that same
#   css block (marker bumped): the #3/#4 overlay put the 26vh pad
#   and the right-hand menu on top of the stage because the
#   console was widened to 142vh, and the column still overflowed
#   (~104.7vh, creator bar clipped). Now the field console spans
#   the full width with no centring transform, the stage shrinks
#   to 114vh wide (68.4vh tall, centred), and the pad / A key /
#   menu sit in the sky margins beside the stage; the hint chip
#   tracks the stage's top-left corner via calc()
# - build #6 reworks the landscape field-mode rules again
#   (marker bumped): on device the #5 pad / A key still looked
#   cut. Measured root cause: with #panel forced static, the
#   .mapPanel overlay's containing block is #console (top:1% +
#   height:98%, so its bottom edge sits at 99% of the page),
#   while the in-flow creator bar (justify-content:center column)
#   ends at ~93% and has z-index:20 over the overlay's 6 - the
#   black bar paints over the pad's down arm and the A key's
#   lower half, and the stage is stuck at 114vh wide inside the
#   console column. Now, in landscape field mode only: #console
#   is position:static with no transform, so every overlay's
#   containing block is #game (the viewport); #screen fills
#   #game and #stage is centred at full height with its exact
#   480/288 box (click-to-move mapping stays exact); header and
#   creator bar become slim overlay strips (top / bottom-centre,
#   clear of the corners); pad, A key and menu are anchored to
#   the viewport corners, translucent, fully inside the screen
set -eu
cd "$(dirname "$0")/.."
ROOT="${PWD}"
BASE="http://47.105.55.25/game2"
DEST="${ROOT}/KnowledgeElf/Resources/game"
EXPECTED_QUESTIONS=2608
EXPECTED_AUDIO=1047

rm -rf "${DEST}"
mkdir -p "${DEST}/css" "${DEST}/js" "${DEST}/data" "${DEST}/audio"

echo "fetch index.html"
curl -fsSL --retry 3 "${BASE}/" -o "${DEST}/index.html"

# Download every css/js asset referenced by index.html, keeping the
# reference's query string for the request but saving under the
# plain path (the game's own relative URLs carry no query except
# the data files, which are fetched explicitly below).
REFS="$(grep -oE '(src|href)="[^"]+"' "${DEST}/index.html" \
  | sed -E 's/^(src|href)="//; s/"$//' | grep -E '^(css|js)/' || true)"
for REF in ${REFS}; do
  PLAIN="$(printf '%s' "${REF}" | cut -d '?' -f 1)"
  echo "fetch ${REF}"
  curl -fsSL --retry 3 "${BASE}/${REF}" -o "${DEST}/${PLAIN}"
done

echo "fetch data/questions.json + data/default-bank.js"
curl -fsSL --retry 3 "${BASE}/data/questions.json?v=282" -o "${DEST}/data/questions.json"
curl -fsSL --retry 3 "${BASE}/data/default-bank.js?v=282" -o "${DEST}/data/default-bank.js"

echo "verify question bank"
python3 - "${DEST}/data/questions.json" "${EXPECTED_QUESTIONS}" <<'PYEOF'
import json, sys
path, expected = sys.argv[1], int(sys.argv[2])
with open(path, encoding="utf-8") as fh:
    rows = json.load(fh)
assert isinstance(rows, list), "question bank is not a list"
assert len(rows) == expected, "question count %d != expected %d" % (len(rows), expected)
print("questions OK:", len(rows))
PYEOF

echo "collect speech audio list from js/voices.js"
grep -oE 'audio/[a-f0-9]+\.mp3' "${DEST}/js/voices.js" | sort -u > "${DEST}/audio-list.txt"
COUNT="$(wc -l < "${DEST}/audio-list.txt" | tr -d ' ')"
if [ "${COUNT}" != "${EXPECTED_AUDIO}" ]; then
  echo "audio list count ${COUNT} != expected ${EXPECTED_AUDIO}" >&2
  exit 1
fi

echo "download ${COUNT} speech mp3 files"
cat "${DEST}/audio-list.txt" | xargs -P 8 -I{} \
  sh -c 'curl -fsSL --retry 3 "${1}/${2}" -o "${3}/${2}"' _ "${BASE}" {} "${DEST}"

GOT="$(find "${DEST}/audio" -name '*.mp3' | wc -l | tr -d ' ')"
if [ "${GOT}" != "${EXPECTED_AUDIO}" ]; then
  echo "downloaded audio count ${GOT} != expected ${EXPECTED_AUDIO}" >&2
  exit 1
fi
EMPTY="$(find "${DEST}/audio" -name '*.mp3' -size 0 | wc -l | tr -d ' ')"
if [ "${EMPTY}" != "0" ]; then
  echo "${EMPTY} audio files are empty" >&2
  exit 1
fi
rm -f "${DEST}/audio-list.txt"

echo "patch js/main.js: remove the fan-code unlock gate"
MAINJS="${DEST}/js/main.js"
ANCHORS="$(grep -c 'S\.version=2;' "${MAINJS}" || true)"
if [ "${ANCHORS}" != "1" ]; then
  echo "unlock patch anchor count ${ANCHORS} != 1 in js/main.js" >&2
  exit 1
fi
python3 - "${MAINJS}" <<'PYEOF'
import sys
path = sys.argv[1]
with open(path, encoding="utf-8") as fh:
    src = fh.read()
old = "S.version=2;"
new = "S.version=2;S.fanUnlocked=true;"
assert src.count(old) == 1, "anchor count %d != 1" % src.count(old)
src = src.replace(old, new)
assert "S.fanUnlocked=true" in src, "patch did not land"
with open(path, "w", encoding="utf-8") as fh:
    fh.write(src)
print("unlock patch applied: S.fanUnlocked forced to true")
PYEOF
if ! grep -q 'S\.fanUnlocked=true' "${MAINJS}"; then
  echo "unlock patch verification failed: S.fanUnlocked=true not in js/main.js" >&2
  exit 1
fi
echo "unlock patch verified in js/main.js"

echo "patch js/main.js: emulator-style one-piece dpad (build #3)"
python3 - "${MAINJS}" <<'PYEOF'
import sys
path = sys.argv[1]
with open(path, encoding="utf-8") as fh:
    src = fh.read()

# The original pad is a 3x3 grid of four separate buttons, each with
# its own pointer capture: sliding a finger to a neighbouring key
# loses the capture and movement stops. Replace the markup with a
# single cross-shaped pad (arms + centre drawn as one piece) ...
old_html = """'<div class="dpad"><span></span><button aria-label="上" data-dir="up" class="key">▲</button><span></span><button aria-label="左" data-dir="left" class="key">◀</button><span class="key mid"></span><button aria-label="右" data-dir="right" class="key">▶</button><span></span><button aria-label="下" data-dir="down" class="key">▼</button></div>'+"""
new_html = """'<div class="dpad xpad" data-active-dir="" role="group" aria-label="方向键"><span></span><span class="xarm up">▲</span><span></span><span class="xarm left">◀</span><span class="xmid"></span><span class="xarm right">▶</span><span></span><span class="xarm down">▼</span></div>'+"""
assert src.count(old_html) == 1, "dpad html anchor count %d != 1" % src.count(old_html)
src = src.replace(old_html, new_html)
assert "dpad xpad" in src, "dpad html patch did not land"

# ... and the per-button bindings with one container-level pointer
# handler: capture on the pad, direction from the pointer offset
# (dead zone in the centre, dominant axis wins - the world only
# moves in four directions), pointermove re-presses on direction
# change so the player can slide to steer without lifting.
old_bind = """ for(let b of panel.querySelectorAll('[data-dir]')){
  b.onpointerdown=e=>{e.preventDefault();try{b.setPointerCapture(e.pointerId)}catch(_){}press(b.dataset.dir)};
  b.onpointerup=b.onpointercancel=b.onlostpointercapture=()=>{keys=''}
 }"""
new_bind = """ const pad=panel.querySelector('.xpad');
 if(pad){
  let padPid=null,padDir='';
  const padDirAt=e=>{
   const r=pad.getBoundingClientRect(),dx=e.clientX-(r.left+r.width/2),dy=e.clientY-(r.top+r.height/2),dead=r.width*.14;
   const ax=dx>dead?'right':(dx<-dead?'left':'');
   const ay=dy>dead?'down':(dy<-dead?'up':'');
   if(!ax)return ay;if(!ay)return ax;
   const mx=Math.abs(dx),my=Math.abs(dy);
   if(padDir===ax&&my<mx*1.25)return ax;
   if(padDir===ay&&mx<my*1.25)return ay;
   return mx>my?ax:ay
  };
  const padSet=e=>{
   const d=padDirAt(e);
   if(d===padDir)return;
   padDir=d;pad.dataset.activeDir=d;
   keys=d;held=time
  };
  const padEnd=e=>{
   if(padPid===null||e.pointerId!==padPid)return;
   padPid=null;padDir='';pad.dataset.activeDir='';keys=''
  };
  pad.onpointerdown=e=>{e.preventDefault();if(padPid!==null)return;padPid=e.pointerId;try{pad.setPointerCapture(e.pointerId)}catch(_){}padSet(e)};
  pad.onpointermove=e=>{if(padPid!==null&&e.pointerId===padPid)padSet(e)};
  pad.onpointerup=pad.onpointercancel=padEnd
 }"""
assert src.count(old_bind) == 1, "dpad binding anchor count %d != 1" % src.count(old_bind)
src = src.replace(old_bind, new_bind)
assert "padDirAt" in src, "dpad binding patch did not land"
assert "data-dir" not in src, "stale data-dir reference left in js/main.js"

with open(path, "w", encoding="utf-8") as fh:
    fh.write(src)
print("dpad patch applied: one-piece cross pad + container slide binding")
PYEOF
if ! grep -q 'padDirAt' "${MAINJS}"; then
  echo "dpad patch verification failed: padDirAt not in js/main.js" >&2
  exit 1
fi
echo "dpad patch verified in js/main.js"

echo "patch css/game.css: append build #6 styles (xpad + landscape)"
GAMECSS="${DEST}/css/game.css"
CSSMARKER='build #8 patch (fetch_game.sh)'
if grep -q "${CSSMARKER}" "${GAMECSS}"; then
  echo "css patch marker already present in css/game.css" >&2
  exit 1
fi
cat >> "${GAMECSS}" <<'CSSEOF'

/* === build #8 patch (fetch_game.sh): emulator dpad + landscape layout === */
.xpad{position:relative;filter:drop-shadow(0 3px 0 #141d33)}
.xpad>span{display:flex;align-items:center;justify-content:center}
.xpad .xarm,.xpad .xmid{background:#415378;color:#fff;font-size:2.4vh;line-height:1}
.xpad .xmid{background:#293a5d}
.xpad .xarm.up{border:var(--px) solid var(--ink);border-bottom:0;border-radius:6px 6px 0 0}
.xpad .xarm.down{border:var(--px) solid var(--ink);border-top:0;border-radius:0 0 6px 6px}
.xpad .xarm.left{border:var(--px) solid var(--ink);border-right:0;border-radius:6px 0 0 6px}
.xpad .xarm.right{border:var(--px) solid var(--ink);border-left:0;border-radius:0 6px 6px 0}
.xpad[data-active-dir="up"] .xarm.up,.xpad[data-active-dir="down"] .xarm.down,.xpad[data-active-dir="left"] .xarm.left,.xpad[data-active-dir="right"] .xarm.right{background:#5d76ab;box-shadow:inset 0 3px 6px #10182e99}
@media (orientation:landscape) and (min-aspect-ratio:13/10){
 #game[data-panel="field"] #console{position:static;transform:none;height:auto}
 #game[data-panel="field"] #screen{position:absolute;inset:0;width:auto;height:auto;background:transparent;box-shadow:none;z-index:1}
 #game[data-panel="field"] #stage{left:50%;top:50%;right:auto;bottom:auto;transform:translate(-50%,-50%);width:min(166.67vh,100%);height:auto;aspect-ratio:480/288}
 #game[data-panel="field"] #resetPuzzle{top:9vh;left:50%;transform:translateX(-50%);width:24vh;height:6vh}
 #game[data-panel="field"] header{position:absolute;top:.8vh;left:1vh;right:1vh;height:7.4vh;z-index:7}
 #game[data-panel="field"] #panel{position:static;height:0;min-height:0}
 #game[data-panel="field"] .mapPanel{position:absolute;inset:0;padding:0;background:none;border:0;box-shadow:none;pointer-events:none;z-index:6}
 #game[data-panel="field"] .mapPanel>*{pointer-events:auto}
 #game[data-panel="field"] .mapPanel .dpad{position:absolute;left:1.5vh;bottom:2vh;width:40vh;height:40vh;padding:2vh;opacity:.82}
 #game[data-panel="field"] .mapPanel .dpad .xarm{font-size:4.6vh}
 #game[data-panel="field"] .mapPanel .actkey{position:absolute;right:2vh;bottom:2.5vh;width:14vh;height:14vh;font-size:5.2vh;opacity:.85}
 #game[data-panel="field"] .mapPanel .navMenu{position:absolute;right:2vh;bottom:19.5vh;display:flex;flex-direction:column;height:auto;width:17vh;gap:1vh;flex:none;opacity:.9}
 #game[data-panel="field"] .mapPanel .navMenu button{flex:none;font-size:2.4vh;padding:.32em .4em}
 #game[data-panel="field"] .mapPanel #mapHint{position:absolute;left:2vh;top:9.4vh;max-width:37vh;background:#fff9dfd9;border:var(--px) solid var(--ink);border-radius:calc(var(--px)*2);padding:.45em .65em;font-size:2vh;line-height:1.35;letter-spacing:0}
 #game[data-panel="field"] #creatorBar{position:absolute;left:auto;right:1vh;top:9.5vh;transform:none;bottom:auto;width:24vh;margin:0;padding:6px;flex-direction:column;align-items:stretch;gap:6px;z-index:8;font-size:12px}
 #game[data-panel="field"] #creatorBar>span{white-space:normal;text-align:center;line-height:1.35}
 #game[data-panel="field"] #creatorBar .barBtns{flex-direction:column;align-items:stretch;gap:5px}
 #game[data-panel="field"] #creatorBar .miniHonor,#game[data-panel="field"] #creatorBar .newsBtn{font-size:12px;padding:5px 2px;min-height:28px;display:flex;align-items:center;justify-content:center}
 #game[data-screen="start"] #intro{gap:1.6vh}
 #game[data-screen="start"] #logo{width:auto;height:15vh;max-width:80%}
 #game[data-screen="start"] #cards{width:min(96%,102vh);gap:2vh}
 #game[data-screen="start"] .card .label{font-size:3.6vh}
 #game[data-screen="start"] .card .type{font-size:2.3vh}
 #game[data-screen="start"] .pick{font-size:2.9vh}
 #game[data-screen="start"] #welcome{width:min(96%,102vh);min-height:0;padding:1vh 2.5vh 1vh 11vh;font-size:2.3vh}
 #game[data-screen="start"] #doctor{width:9vh;height:9vh;left:1.2vh;bottom:.6vh}
 #game[data-screen="start"] #introHonor{width:min(96%,102vh);padding:.55vh 1.2vh;font-size:1.9vh}
 #game[data-screen="start"] #introHonor .honorTicker,#game[data-screen="start"] #introHonor .honorBtn{font-size:1.9vh}
 #game:not([data-screen="start"]):not([data-screen="evolve"]):not([data-panel="field"]) #console{width:min(96%,95vh)}
}
CSSEOF
if ! grep -q "${CSSMARKER}" "${GAMECSS}"; then
  echo "css patch verification failed: marker not in css/game.css" >&2
  exit 1
fi
echo "css patch verified in css/game.css"

echo "game fetch OK: questions=${EXPECTED_QUESTIONS} audio=${GOT}"
du -sh "${DEST}"
