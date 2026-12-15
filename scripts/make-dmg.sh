#!/bin/zsh
# Packages a signed, notarized and stapled Wilco.app into the download:
# a disk image holding the app and a shortcut to Applications, itself
# signed with Developer ID, notarized and stapled. The window's look comes
# from scripts/dmg/.
#
#   scripts/make-dmg.sh <path to stapled Wilco.app> <version> <output folder>
#
# Needs the Developer ID certificate and the wilco-notary profile described
# in docs/RELEASING.md. Prints the image's SHA-256 at the end.
set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "usage: $0 <Wilco.app> <version> <output folder>" >&2
  exit 64
fi
app=$1
version=$2
out=$3

if [[ ! "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  echo "version must look like 0.4.1, got: $version" >&2
  exit 64
fi
if [[ ! -d "$app" || "${app:t}" != "Wilco.app" ]]; then
  echo "not a Wilco.app bundle: $app" >&2
  exit 66
fi

# The app inside must already be notarized and stapled, so it opens
# offline once it has been copied out of the image.
xcrun stapler validate "$app"
codesign --verify --deep --strict "$app"

dmg="$out/Wilco-$version.dmg"
"${0:A:h}/dmg/layout-dmg.sh" "$app" "Wilco $version" "$dmg"

codesign --sign "Developer ID Application" --timestamp "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile wilco-notary --wait
xcrun stapler staple "$dmg"

# The same check a downloaded image gets when it is opened.
spctl --assess --type open --context context:primary-signature -vv "$dmg"
shasum -a 256 "$dmg"
