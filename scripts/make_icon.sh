#!/bin/sh
# Regenerate the AppIcon PNG from the committed base64 copy.
# The icon (pixel-art elf on green, 1024x1024) is stored as base64
# text at KnowledgeElf/Resources/icon-1024.png.b64 so the whole
# project can be pushed as plain text; CI runs this script before
# xcodebuild.
set -eu
cd "$(dirname "$0")/.."
OUT="KnowledgeElf/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
if [ -f "$OUT" ]; then
  echo "icon already present: $OUT"
  exit 0
fi
# base64 -D is macOS syntax; fall back to GNU --decode.
base64 -D -i KnowledgeElf/Resources/icon-1024.png.b64 -o "$OUT" 2>/dev/null \
  || base64 --decode KnowledgeElf/Resources/icon-1024.png.b64 > "$OUT"
ls -l "$OUT"
