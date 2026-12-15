# Disk image window — design

Date: 2026-12-14. Size: a small change. Status: approved (the user picked the
light, framed look from three mockups and asked for it to be built).

## Intent

Dragging Wilco to Applications works, but the disk image opens as a bare
Finder window. It should look designed, like other Mac apps' images.

- **Goals:** a 660 × 420 window with the Wilco name, the app and the
  Applications shortcut in one white frame, the icon's waveform turning into
  an arrow, and "Drag Wilco onto Applications to install".
- **Non-goals:** changing the app, the signing steps or the install steps.
- **Anti-goals:** a layout step that can touch the signed app, or a broken
  window that is only noticed after release.

## Constraints

- Finder draws icon names in black over a background picture, so the area
  behind them must be light.
- A compressed image is read-only, so the layout is made in a writable image
  that is then converted.
- Nothing may be written onto `Wilco.app` (no hidden-extension flag): Finder
  information breaks the strict signature check.

## Approaches

| Approach | Trade-off |
|---|---|
| **Ask Finder to lay it out (picked)** | No new tools. Needs a logged-in Mac and permission to control Finder; releases are built by hand, so that's fine. |
| `create-dmg` or `dmgbuild` | The same result with a dependency in the release process. |
| Commit a ready-made `.DS_Store` | No Finder needed, but it is opaque and ties the background to one volume name. |

Looks considered: navy with boxes (names need pale pads), **light and
framed (picked)**, navy header.

## Parts

- `scripts/dmg/background.swift` draws `scripts/dmg/background.tiff` (normal
  and Retina sizes in one file). Both are committed.
- `scripts/dmg/layout-dmg.sh` builds the unsigned image, then mounts the
  result and checks the window, icon positions, background and app signature.
- `scripts/make-dmg.sh` calls it, then signs, notarizes and staples as before.

## Security checklist

The app is unchanged: nothing new is read, sent or listened to. The scripts
run only on the maintainer's Mac, and the image holds one extra file, the
background picture.
