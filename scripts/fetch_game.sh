#!/bin/sh
# Fetch the complete 《知识精灵大冒险 2.4》 web game from its origin
# site into KnowledgeElf/Resources/game/ at build time. The game
# files are NOT committed to this repository; CI runs this script
# before xcodebuild (mirrored by .github/workflows/build-ipa.yml),
# and it can also be run locally to populate a working copy.
#
# Origin: http://47.105.55.25/game2/ (author: 抖音 ZUOYOUBF @伴你佐佑,
# free sharing, no resale). Game version: 2.4 (page title).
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
curl -fsSL --retry 3 "${BASE}/data/questions.json?v=240a" -o "${DEST}/data/questions.json"
curl -fsSL --retry 3 "${BASE}/data/default-bank.js?v=240a" -o "${DEST}/data/default-bank.js"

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

echo "game fetch OK: questions=${EXPECTED_QUESTIONS} audio=${GOT}"
du -sh "${DEST}"
