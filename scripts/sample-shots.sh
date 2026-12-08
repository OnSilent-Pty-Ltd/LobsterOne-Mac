#!/bin/zsh
# Draws app screens on the sample account to 2x PNGs, one launch per screen.
#
#   scripts/sample-shots.sh <out dir> [screen ...]     (default: popover dashboard sounds)
#
# Builds Debug first. Screens are the LOBSTERONE_SAMPLE_OPEN names in the README's "Sample data".
# Quit the installed LobsterOne first, or its menu bar item sits next to the sample one.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?out dir}"; shift || true
(( $# )) || set -- popover dashboard sounds
mkdir -p "$OUT"
xcodebuild -project LobsterOne/LobsterOne.xcodeproj -scheme LobsterOne -configuration Debug \
  -derivedDataPath .build/xcode build -quiet
APP=.build/xcode/Build/Products/Debug/LobsterOne.app/Contents/MacOS/LobsterOne
for s in "$@"; do
  rm -f "$OUT/$s.png"
  LOBSTERONE_SAMPLE_DATA=1 LOBSTERONE_SAMPLE_OPEN=$s LOBSTERONE_SAMPLE_SHOT="$OUT/$s.png" "$APP" >/dev/null 2>&1 &
  pid=$!
  for _ in {1..25}; do kill -0 $pid 2>/dev/null || break; sleep 1; done
  if kill -0 $pid 2>/dev/null; then kill $pid; echo "$s: no picture after 25s, stopped"; continue; fi
  [[ -f "$OUT/$s.png" ]] && echo "$s: $OUT/$s.png" || echo "$s: no picture"
done
