#!/bin/zsh
# Builds the disk image people download, unsigned: Wilco.app beside a
# shortcut to Applications, in a window with a background picture.
# make-dmg.sh calls this, then signs and notarizes the result. Run it on its
# own to try the window without waiting for Apple:
#
#   scripts/dmg/layout-dmg.sh <path to Wilco.app> <volume name> <output.dmg>
#
# Finder does the layout, so run it logged in to the Mac. A window opens and
# closes, and macOS may ask once to let Terminal control Finder.
set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "usage: $0 <Wilco.app> <volume name> <output.dmg>" >&2
  exit 64
fi
app=$1
volume=$2
dmg=$3
here=${0:A:h}
mount="/Volumes/$volume"

if [[ ! -d "$app" || "${app:t}" != "Wilco.app" ]]; then
  echo "not a Wilco.app bundle: $app" >&2
  exit 66
fi
# Finder stores the background by volume name, so a second volume with the
# same name would get the wrong one.
if [[ -e "$mount" ]]; then
  echo "\"$volume\" is already mounted. Eject it and try again." >&2
  exit 75
fi

mkdir -p "${dmg:h}"
work=$(mktemp -d "${dmg:h}/dmg-work.XXXXXX")
mounted=
eject() {
  local try
  for try in {1..10}; do
    hdiutil detach "$mount" -quiet 2>/dev/null && { mounted=; return 0 }
    sleep 1
  done
  echo "could not eject $mount" >&2
  return 1
}
cleanup() {
  [[ -n "$mounted" ]] && eject
  rm -rf "$work"
}
trap cleanup EXIT

# Mounts an image and waits until Finder has noticed it.
attach() {
  local try
  hdiutil attach "$1" -noautoopen -quiet
  mounted=1
  for try in {1..40}; do
    [[ "$(osascript -e 'on run argv' -e 'tell application "Finder" to exists disk (item 1 of argv)' \
      -e 'end run' "$volume")" == true ]] && return 0
    sleep 0.5
  done
  echo "Finder did not see $mount" >&2
  return 1
}

# A compressed image is read-only, so lay out a writable one and convert it.
megabytes=$(( $(du -sm "$app" | cut -f1) + 40 ))
hdiutil create -volname "$volume" -size "${megabytes}m" -fs APFS -quiet "$work/writable.dmg"
attach "$work/writable.dmg"
ditto "$app" "$mount/Wilco.app"
ln -s /Applications "$mount/Applications"
mkdir "$mount/.background"
cp "$here/background.tiff" "$mount/.background/background.tiff"

# Positions match the frame and arrow in background.swift. The window is the
# picture plus a 32-point title bar. Don't set anything on the app itself,
# such as "extension hidden": that breaks its signature.
osascript - "$volume" <<'APPLESCRIPT'
on run argv
  tell application "Finder" to tell disk (item 1 of argv)
    open
    delay 1
    set win to container window
    set current view of win to icon view
    set toolbar visible of win to false
    set statusbar visible of win to false
    set pathbar visible of win to false
    set opts to icon view options of win
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Wilco.app" to {170, 205}
    set position of item "Applications" to {490, 205}
    set bounds of win to {300, 180, 960, 632}
    delay 1
    close win
  end tell
end run
APPLESCRIPT

# Finder writes the layout a moment after the window closes.
for try in {1..20}; do
  grep -aq background.tiff "$mount/.DS_Store" 2>/dev/null && break
  sleep 0.5
done
sync
eject

# ULFO: LZFSE-compressed, read-only.
hdiutil convert "$work/writable.dmg" -format ULFO -quiet -o "$work/finished.dmg"

# Check the finished image the way a person would meet it. It only reaches
# the output folder once it passes.
attach "$work/finished.dmg"
layout=$(osascript - "$volume" <<'APPLESCRIPT'
on run argv
  tell application "Finder" to tell disk (item 1 of argv)
    open
    delay 1
    set win to container window
    set {x1, y1, x2, y2} to bounds of win
    set {appX, appY} to position of item "Wilco.app"
    set {folderX, folderY} to position of item "Applications"
    set found to ((x2 - x1) as text) & "x" & ((y2 - y1) as text)
    set found to found & " " & (icon size of icon view options of win as text)
    set found to found & " " & appX & "," & appY & " " & folderX & "," & folderY
    close win
    return found
  end tell
end run
APPLESCRIPT
)
expected="660x452 112 170,205 490,205"
if [[ "$layout" != "$expected" ]]; then
  echo "the window did not keep its layout: got \"$layout\", expected \"$expected\"" >&2
  exit 1
fi
if ! grep -aq background.tiff "$mount/.DS_Store" || ! cmp -s "$here/background.tiff" "$mount/.background/background.tiff"; then
  echo "the window lost its background picture" >&2
  exit 1
fi
codesign --verify --deep --strict "$mount/Wilco.app"
eject
mv -f "$work/finished.dmg" "$dmg"
echo "built $dmg"
