# Releasing Wilco

How to build, sign, notarize and publish a Wilco release on GitHub. Releases
are built by hand on the maintainer's Mac: CI builds unsigned and has no
access to the signing certificate.

A release takes about 10 minutes, most of it waiting for Apple.

## What you need (once)

- A **Developer ID Application** certificate for team `B46GNF8BU6` in the
  login keychain. Check with:
  ```
  security find-identity -v -p codesigning
  ```
- A **notary profile** called `wilco-notary` in the keychain. Make an
  app-specific password at account.apple.com (Sign-In and Security, then
  App-Specific Passwords), then run this in Terminal and paste the password
  when asked:
  ```
  xcrun notarytool store-credentials wilco-notary --apple-id <Apple ID> --team-id B46GNF8BU6
  ```
  Don't pass `--password` on the command line; it ends up in shell history.
  Check the profile works with
  `xcrun notarytool history --keychain-profile wilco-notary`.
- The GitHub CLI, logged in: `gh auth status`.
- The **update signing key** in the login keychain, under the account name
  `wilco`. Sparkle's `generate_keys --account wilco -p` prints its public
  half, which must match `SUPublicEDKey` in `Config/Info.plist`. The tools
  are in `SourcePackages/artifacts/sparkle/Sparkle/bin` inside Xcode's
  DerivedData folder for Wilco. The backup is in
  the maintainer's Passwords app, as "Wilco update signing key":
  `generate_keys --account wilco -x <file>` exports it, and `-f <file>`
  puts it back. Anyone with that file can sign updates, so never leave a copy
  on disk, in iCloud Drive or in the repository. If the key is lost, make a new
  one and ship it in an update signed with the same Developer ID; installed
  copies accept that after about 20 days.
- **GitHub Pages** turned on for the `gh-pages` branch, which holds only the
  update feed.

## Before you build

1. Decide what goes out. Releases are built from a commit on `main`. Note
   which features in the README status table are "tested, not yet tried in
   the app" and say so in the notes, or wait until they're verified.
2. Bump the version in `Wilco.xcodeproj` (Debug and Release both): raise
   `MARKETING_VERSION` (0.3.0, 0.3.1, 0.4.0…) and `CURRENT_PROJECT_VERSION`
   (the build number, which only goes up). Land it on `main`.
3. Run the package tests and the CI build command from `CLAUDE.md`.

## Build, sign and notarize

Work in a scratch folder outside the repo, and **not on the Desktop or in
Documents** when iCloud Drive syncs them: iCloud adds Finder attributes to
the signed bundle and breaks its signature. For example:

```
R=~/wilco-release-<version> && mkdir -p $R
```

1. **Archive** a Release build:
   ```
   xcodebuild archive -project Wilco.xcodeproj -scheme Wilco \
     -configuration Release -destination 'generic/platform=macOS' \
     -archivePath $R/Wilco.xcarchive -allowProvisioningUpdates
   ```
2. **Export** with Developer ID signing, using `Config/ExportOptions.plist`:
   ```
   xcodebuild -exportArchive -archivePath $R/Wilco.xcarchive \
     -exportPath $R/export -exportOptionsPlist Config/ExportOptions.plist \
     -allowProvisioningUpdates
   ```
3. **Check the signature.** The authority should be
   "Developer ID Application" and the flags should include `runtime`
   (hardened runtime, which notarization requires):
   ```
   codesign -dv --verbose=2 $R/export/Wilco.app
   codesign --verify --deep --strict $R/export/Wilco.app
   codesign -d --entitlements - --xml $R/export/Wilco.app | plutil -p -
   ```
   The strict check must pass with no output. "resource fork, Finder
   information, or similar detritus" means the folder is synced; start
   again in another one. The entitlements must be audio input only.
4. **Notarize.** Zip with `ditto` (it keeps signatures intact) and wait for
   Apple, usually a few minutes:
   ```
   ditto -c -k --keepParent $R/export/Wilco.app $R/Wilco-notarize.zip
   xcrun notarytool submit $R/Wilco-notarize.zip --keychain-profile wilco-notary --wait
   ```
   If the status is `Invalid`, read why with
   `xcrun notarytool log <submission id> --keychain-profile wilco-notary`.
5. **Staple** the ticket so Gatekeeper can check the app offline (venues
   often have no internet), then run the same check a download gets. It
   should say `accepted` and `source=Notarized Developer ID`:
   ```
   xcrun stapler staple $R/export/Wilco.app
   spctl --assess --type execute -vv $R/export/Wilco.app
   ```
6. **Make the download.** Wilco ships as a disk image: the app beside a
   shortcut to Applications, so people drag it into place. Never as a `.pkg`
   installer (see `docs/SPEC.md` §12). The script builds the image from the
   stapled app, signs it with Developer ID, notarizes and staples it, runs
   the check a downloaded image gets, and prints its checksum. Note the
   checksum. It takes a second wait for Apple:
   ```
   scripts/make-dmg.sh $R/export/Wilco.app <version> $R
   ```
   The `spctl` line should say `accepted` and
   `source=Notarized Developer ID`. On macOS 27 `hdiutil` prints a
   deprecation warning; it still works and runs on every macOS the
   maintainer might build on.

   Finder lays out the window, so run this logged in to the Mac. A window
   opens and closes twice, and the first time macOS asks to let Terminal
   control Finder: click **Allow**. Eject any mounted image of the same
   version first. The script stops before signing if the window lost its
   layout.

   To change the look, edit `scripts/dmg/background.swift`, redraw the
   picture, then build an unsigned image to try:
   ```
   swift scripts/dmg/background.swift scripts/dmg/background.tiff
   scripts/dmg/layout-dmg.sh $R/export/Wilco.app "Wilco Preview" $R/Wilco-Preview.dmg
   ```

   The app is notarized and stapled on its own first (steps 4–5) because
   the image's ticket doesn't travel with the app once it's copied out: a
   venue Mac with no internet checks the app's own ticket.
7. **Try the image.** Open it, drag Wilco onto Applications, eject it, and
   open Wilco from Applications. Opening Wilco straight from the image
   instead should show the "Move Wilco to your Applications folder" notice.

## Publish

1. Tag the exact commit you built, and push the tag:
   ```
   git tag -a v<version> <commit> -m "Wilco <version>"
   git push origin v<version>
   ```
2. Write release notes: what's new, what isn't in the build yet, macOS 26
   or later, and install steps: open the `.dmg`, drag Wilco onto
   Applications, eject it, open Wilco from Applications. Use the previous
   release as a template.
3. Create the release. Use `--prerelease` while the README says Wilco is in
   testing:
   ```
   gh release create v<version> $R/Wilco-<version>.dmg --prerelease \
     --verify-tag --title "Wilco <version>" --notes-file notes.md
   ```
4. Download it back and check the checksum matches step 6:
   ```
   gh release download v<version> -p 'Wilco-<version>.dmg' -D $R/check
   shasum -a 256 $R/check/Wilco-<version>.dmg
   ```
5. Open the download on another Mac. It should open with only the usual
   "downloaded from the internet" prompt, then ask for the microphone.
6. **Tell installed copies.** Do this last: once the feed is up, Wilco
   offers the update to everyone. Make the feed from the image you
   built, not the downloaded copy: signing it vouches for it. Paste this as
   one block. It stops at the first failure, such as GitHub's copy being
   different, and then nothing is published:
   ```
   rm -f $R/appcast.xml &&
   cmp $R/check/Wilco-<version>.dmg $R/Wilco-<version>.dmg &&
   scripts/make-appcast.sh $R/Wilco-<version>.dmg <version> notes.md $R &&
   git fetch origin gh-pages &&
   git worktree add $R/pages origin/gh-pages --detach &&
   cp $R/appcast.xml $R/pages/ &&
   git -C $R/pages add appcast.xml &&
   git -C $R/pages commit -m "Feed: Wilco <version>" &&
   git -C $R/pages push origin HEAD:gh-pages &&
   git worktree remove $R/pages
   ```
   To try again after a failure, first run
   `git worktree remove --force $R/pages` if that folder exists.

   After a minute or two, check what GitHub serves is the same file, then
   choose **Check for Updates…** in the previous version:
   ```
   curl -s https://ic3burg.github.io/Wilco/appcast.xml | cmp - $R/appcast.xml
   ```
   Never edit the feed by hand: that breaks its signature. To withdraw a bad
   release, put the previous version's feed back the same way. That stops new
   installs, but doesn't move anyone back.
7. Add the release to `docs/PROGRESS.md`.
8. Tidy up older releases: keep the new one and the one before it, in case
   the new one fails on a show. Delete the others' release pages and
   downloads but **keep their git tags**, so the code can still be found:
   `gh release delete v<version>` (never with `--cleanup-tag`). This is
   a standing rule (2026-12-26): do it with every release, without asking.
   A deleted page can't be restored, so first check that the new release is
   published, its download matches and the feed is live.

## Which macOS versions

Wilco supports the current macOS and the one a year before it (decided
2026-12-17): macOS 27 and 26 today. The deployment target can move to 27
once macOS 28 is out.

## Later

- **Building releases in CI** would need the Developer ID certificate and
  notary credentials as GitHub secrets. Until releases are frequent,
  building by hand keeps those off GitHub.
