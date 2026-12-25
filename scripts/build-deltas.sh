#!/bin/bash
set -euo pipefail

# Builds Sparkle partial updates: for each of the last few releases, a file holding only what
# changed since. A Mac on one of those releases downloads that instead of the whole app.
# Nothing here signs, uploads or touches the feed; publish-deltas.sh does that.
#
#   build-deltas.sh <new-dmg> <version> <previous-appcast> <BinaryDelta> <output-dir>
#
# Which releases came before is read from the appcast that was live until now: it names the last
# release, and its partial updates name the ones before that. So there is no list to keep, and
# the job needs no right to read or list the bucket: the images are public.
#
# Leaves <output-dir>/<name>.delta with <name>.txt beside it: the build it updates, then the size
# of that build's Sparkle and some of its languages, which Sparkle checks before it picks a
# partial update. Exits 1 if any could not be built; the finished ones are good all the same.

USAGE="Usage: build-deltas.sh <new-dmg> <version> <previous-appcast> <BinaryDelta> <output-dir>"
NEW_DMG="${1:?$USAGE}"
VERSION="${2:?$USAGE}"
PREVIOUS_APPCAST="${3:?$USAGE}"
BINARY_DELTA="${4:?$USAGE}"
OUTPUT_DIR="${5:?$USAGE}"

# Sparkle's own default. Macs check every hour, so nearly all are one release behind.
KEEP=5
# No new one is started after this many seconds, so the newest few always get out.
DEADLINE=600
# Local tests set these two; a release uses the defaults.
RELEASES_URL="${RELEASES_URL:-https://releases.lobsterone.ai/mac}"
# Our Developer ID, as macOS itself states it. An image that fails this is never mounted.
REQUIREMENT="${DMG_REQUIREMENT:-anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"7W5LRA7TSX\"}"

WORK=$(mktemp -d)
MOUNT="$WORK/mount"
mkdir -p "$MOUNT" "$OUTPUT_DIR"
cleanup() {
  hdiutil detach "$MOUNT" -quiet 2>/dev/null || true
  rm -rf "$WORK"
}
trap cleanup EXIT

plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist"; }

# copy_app <dmg> <destination>: checks who signed the image, then copies the app out of it.
copy_app() {
  codesign --verify --strict -R="$REQUIREMENT" "$1" || return 1
  hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MOUNT" "$1" >/dev/null || return 1
  ditto "$MOUNT/LobsterOne.app" "$2" || { hdiutil detach "$MOUNT" -quiet; return 1; }
  hdiutil detach "$MOUNT" -quiet || hdiutil detach "$MOUNT" -force -quiet
}

# build_delta <old-version>
build_delta() {
  local old_version="$1" old_build="${1##*.}"
  local dir="$WORK/$old_build" name="LobsterOne-${VERSION}-from-${old_version}"
  local old="$dir/LobsterOne.app" sparkle size locales
  mkdir -p "$dir" || return 1

  curl -fsSL --retry 2 --max-time 180 "$RELEASES_URL/LobsterOne-${old_version}.dmg" -o "$dir/old.dmg" || return 1
  copy_app "$dir/old.dmg" "$old" || return 1
  if [ "$(plist "$old" CFBundleVersion)" != "$old_build" ] \
    || [ "$(plist "$old" CFBundleIdentifier)" != "$(plist "$NEW_APP" CFBundleIdentifier)" ]; then
    echo "LobsterOne-${old_version}.dmg does not hold build $old_build"
    return 1
  fi

  "$BINARY_DELTA" create "$old" "$NEW_APP" "$dir/$name.delta" || return 1

  # Do what a Mac will do. BinaryDelta refuses a result whose contents or permissions differ
  # from the app it was made for; the signature check is ours.
  "$BINARY_DELTA" apply "$old" "$dir/applied.app" "$dir/$name.delta" || return 1
  codesign --verify --deep --strict "$dir/applied.app" || return 1

  size=$(stat -f%z "$dir/$name.delta") || return 1
  if [ "$size" -ge $((NEW_SIZE * 7 / 8)) ]; then
    echo "Build $old_build: $size bytes is no better than the full $NEW_SIZE, left out"
    rm -rf "$dir"
    return 0
  fi

  sparkle="$old/Contents/Frameworks/Sparkle.framework"
  locales=$(cd "$sparkle/Resources" && ls -d ./*.lproj | sed 's|^\./||; s|\.lproj$||' | grep -vxE 'en|Base' | awk 'NR <= 7' | paste -sd, -) || return 1
  printf '%s\n' "$old_build" "$(stat -L -f%z "$sparkle/Sparkle")" "$locales" > "$dir/$name.txt" || return 1
  # The note goes last: publish-deltas.sh goes by the notes, so it never sees half a delta.
  mv "$dir/$name.delta" "$OUTPUT_DIR/" && mv "$dir/$name.txt" "$OUTPUT_DIR/" || return 1
  echo "Build $old_build: $size bytes instead of $NEW_SIZE"
  rm -rf "$dir"
}

NEW_APP="$WORK/new/LobsterOne.app"
NEW_SIZE=$(stat -f%z "$NEW_DMG")
mkdir -p "$WORK/new"
copy_app "$NEW_DMG" "$NEW_APP"

# Only digits and dots get through, so nothing in the feed can reach a path or a command.
EARLIER=$({ grep -oE '/LobsterOne-[0-9]+(\.[0-9]+){3}\.dmg"' "$PREVIOUS_APPCAST" || true
            grep -oE -- '-from-[0-9]+(\.[0-9]+){3}\.delta"' "$PREVIOUS_APPCAST" || true; } \
  | grep -oE '[0-9]+(\.[0-9]+){3}' | sort -t. -k4,4nr -u \
  | awk -F. -v new="${VERSION##*.}" -v keep="$KEEP" '$4 < new && ++n <= keep') || true
if [ -z "$EARLIER" ]; then
  echo "The previous appcast names no earlier release"
  exit 1
fi

FAILED=0
for old_version in $EARLIER; do
  if [ "$SECONDS" -ge "$DEADLINE" ]; then
    echo "Out of time: $old_version and older get the full download"
    break
  fi
  if ! build_delta "$old_version"; then
    echo "::warning::No partial update from $old_version; it gets the full download"
    rm -rf "${WORK:?}/${old_version##*.}"
    FAILED=1
  fi
done
exit "$FAILED"
