#!/bin/zsh
# Makes the signed update feed that installed copies of Wilco read: one
# entry, for the newest release, with its notes inside.
#
#   scripts/make-appcast.sh <Wilco-x.y.z.dmg> <version> <notes.md> <output folder>
#
# Needs the update signing key in the login keychain (account "wilco") and
# Sparkle's tools, which Xcode downloads with the package. See
# docs/RELEASING.md. For a trial, WILCO_FEED_KEY_FILE signs with a key file
# and WILCO_FEED_URL_PREFIX points the download somewhere else.
set -euo pipefail

if [[ $# -ne 4 ]]; then
  echo "usage: $0 <Wilco-x.y.z.dmg> <version> <notes.md> <output folder>" >&2
  exit 64
fi
dmg=$1
version=$2
notes=$3
out=$4

if [[ ! "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  echo "version must look like 0.4.1, got: $version" >&2
  exit 64
fi
if [[ ! -f "$dmg" || "${dmg:t}" != "Wilco-$version.dmg" ]]; then
  echo "expected a file named Wilco-$version.dmg, got: $dmg" >&2
  exit 66
fi
if [[ ! -s "$notes" ]]; then
  echo "no release notes in: $notes" >&2
  exit 66
fi
if [[ ! -d "$out" ]]; then
  echo "no such folder: $out" >&2
  exit 66
fi

# The tools from the exact Sparkle commit the app is built with. A tag isn't
# enough: a fork can carry the same one, and these tools read the key.
root=${0:A:h:h}
wanted=$(plutil -extract pins json -o - "$root/Wilco.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" \
  | python3 -Ic 'import json,sys; print(next(p["state"]["revision"] for p in json.load(sys.stdin) if p["identity"] == "sparkle"))')
tools=
for packages in ~/Library/Developer/Xcode/DerivedData/Wilco-*/SourcePackages(N/); do
  [[ -x "$packages/artifacts/sparkle/Sparkle/bin/generate_appcast" ]] || continue
  found=$(git -C "$packages/checkouts/Sparkle" rev-parse HEAD 2>/dev/null || true)
  if [[ "$found" == "$wanted" ]]; then tools="$packages/artifacts/sparkle/Sparkle/bin"; break; fi
done
if [[ -z "$tools" ]]; then
  echo "The tools for Sparkle $wanted aren't here yet. Open Wilco.xcodeproj in Xcode once, then try again." >&2
  exit 69
fi

if [[ -n "${WILCO_FEED_KEY_FILE:-}" ]]; then
  key=(--ed-key-file "$WILCO_FEED_KEY_FILE")
else
  key=(--account wilco)
fi
prefix=${WILCO_FEED_URL_PREFIX:-https://github.com/Ic3burG/Wilco/releases/download/v$version/}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$dmg" "$work/"
cp "$notes" "$work/Wilco-$version.md"

"$tools/generate_appcast" $key --embed-release-notes --maximum-versions 1 --maximum-deltas 0 \
  --download-url-prefix "$prefix" --link "https://github.com/Ic3burG/Wilco/releases" "$work"

feed="$work/appcast.xml"
"$tools/sign_update" $key --verify "$feed"
grep -q 'sparkle:edSignature=' "$feed" || { echo "the download isn't signed in the feed" >&2; exit 65 }
grep -q "<sparkle:shortVersionString>$version<" "$feed" || { echo "the image holds a different version, not $version" >&2; exit 65 }
grep -q '<sparkle:minimumSystemVersion>' "$feed" || { echo "the feed doesn't say which macOS is needed" >&2; exit 65 }
grep -q '<sparkle:bundleIdentifier>' "$feed" || { echo "the feed doesn't name the app it is for" >&2; exit 65 }

cp "$feed" "$out/appcast.xml"
echo "$out/appcast.xml"
