#!/bin/bash
set -euo pipefail

# Signs the partial updates from build-deltas.sh, uploads them, and adds them to the live appcast.
#
#   SPARKLE_PRIVATE_KEY=... BUCKET=... publish-deltas.sh <deltas-dir> <appcast> <sign_update>
#
# <appcast> is the one this release already shipped with, offering the full download. It stays
# live, and stays right, until the very last step replaces it with the same feed plus the partial
# updates that were read back from the public address byte for byte. Whatever fails before that
# costs a larger download, never an update.

USAGE="Usage: publish-deltas.sh <deltas-dir> <appcast> <sign_update>"
DELTAS_DIR="${1:?$USAGE}"
APPCAST="${2:?$USAGE}"
SIGN_UPDATE="${3:?$USAGE}"
: "${SPARKLE_PRIVATE_KEY:?}" "${BUCKET:?}"
export -n SPARKLE_PRIVATE_KEY # kept from the commands below, which have no use for it
RELEASES_URL="${RELEASES_URL:-https://releases.lobsterone.ai/mac}"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
ITEMS="$WORK/items.xml"
NEW_APPCAST="$WORK/appcast.xml"
: > "$ITEMS"

attribute() { sed -nE "s/.*$1=\"([^\"]+)\".*/\1/p" "$APPCAST"; }
BUILD=$(attribute sparkle:version)
MARKETING=$(attribute sparkle:shortVersionString)
[[ "$BUILD" =~ ^[0-9]+$ && "$MARKETING" =~ ^[0-9.]+$ ]] || { echo "ERROR: no version in $APPCAST"; exit 1; }

# publish <note>: signs, uploads and reads back one partial update, then lists it.
publish() {
  local delta="${1%.txt}.delta" name build sparkle_size locales signature size
  name=$(basename "$delta")
  { read -r build && read -r sparkle_size && read -r locales; } < "$1" || return 1
  # The key goes in through a pipe, so it is on no command line and in no file. What comes out is
  # never printed: given a key it cannot read, sign_update repeats the key in its error.
  signature=$(printf '%s' "$SPARKLE_PRIVATE_KEY" | tr -d '[:space:]' | "$SIGN_UPDATE" --ed-key-file - -p "$delta") \
    || { echo "sign_update failed"; return 1; }
  [[ "$signature" =~ ^[A-Za-z0-9+/]{86}==$ ]] || { echo "Unexpected signature format"; return 1; }
  [[ "$build" =~ ^[0-9]+$ && "$sparkle_size" =~ ^[0-9]+$ && "$locales" =~ ^[A-Za-z0-9_,-]+$ ]] || return 1
  size=$(stat -f%z "$delta") || return 1

  aws s3 cp "$delta" "s3://${BUCKET}/mac/deltas/$name" --content-type application/octet-stream --no-progress || return 1
  curl -fsSL --retry 3 --max-time 120 "$RELEASES_URL/deltas/$name" -o "$WORK/public" || return 1
  cmp "$delta" "$WORK/public" || return 1

  # The version is repeated on each one because this feed keeps it on the enclosure, and Sparkle
  # reads a partial update's enclosure in place of the full one.
  cat >> "$ITEMS" <<EOF
        <enclosure
          url="${RELEASES_URL}/deltas/${name}"
          length="${size}"
          type="application/octet-stream"
          sparkle:version="${BUILD}"
          sparkle:shortVersionString="${MARKETING}"
          sparkle:deltaFrom="${build}"
          sparkle:deltaFromSparkleExecutableSize="${sparkle_size}"
          sparkle:deltaFromSparkleLocales="${locales}"
          sparkle:edSignature="${signature}" />
EOF
}

FAILED=0
for note in "$DELTAS_DIR"/*.txt; do
  [ -e "$note" ] || continue
  if ! publish "$note"; then
    echo "::warning::Could not publish $(basename "$note" .txt); that build gets the full download"
    FAILED=1
  fi
done
if [ ! -s "$ITEMS" ]; then
  echo "No partial updates to add; the appcast stays as it is"
  exit "$FAILED"
fi

# The shipped feed with one block added before </item>, and nothing else changed.
{
  sed '/<\/item>/,$d' "$APPCAST"
  echo '      <sparkle:deltas>'
  cat "$ITEMS"
  echo '      </sparkle:deltas>'
  sed -n '/<\/item>/,$p' "$APPCAST"
} > "$NEW_APPCAST"
xmllint --noout "$NEW_APPCAST"
if ! sed '/<sparkle:deltas>/,/<\/sparkle:deltas>/d' "$NEW_APPCAST" | cmp - "$APPCAST"; then
  echo "ERROR: adding the partial updates changed something else in the appcast"
  exit 1
fi

aws s3 cp "$NEW_APPCAST" "s3://${BUCKET}/mac/appcast.xml" --content-type "application/xml" --no-progress
echo "The appcast now offers $(grep -c 'sparkle:deltaFrom=' "$NEW_APPCAST") partial update(s) to build $BUILD"
exit "$FAILED"
