# SideStoreVisionInstaller

Mac CLI that pairs an Apple Vision Pro over Wi-Fi and pushes a signed
SideStoreVision.ipa onto it via lockdown's `installation_proxy` — i.e.,
SideStoreVision's bootstrap step, the same role AltServer / Sideloadly fill
for AltStore on iOS today.

CLI now, polished SwiftUI Mac app on top of this CLI later.

## Status (early)

Working:
- `discover` — lists Vision Pros reachable on USB or Wi-Fi
- `pair` — runs the wireless-pair flow (`idevicepair -w pair`) and forwards
  the PIN from your terminal
- `install` — pair-if-needed → push IPA → progress reporting

Not yet built (next iteration):
- Apple ID authentication (anisette + Apple Developer auth)
- Free-cert IPA re-signing (the AltSign-equivalent)

For now, you must hand the CLI an already-signed IPA. Sign with Xcode's
automatic signing (or any other signing flow that produces a valid
xrOS-platform `.ipa`) before running `install`.

## Requirements

- macOS 13+
- Xcode (Swift toolchain)
- `libimobiledevice` — `brew install libimobiledevice`
- `pymobiledevice3` — `pip install pymobiledevice3` (Python 3.11+)

## Build

```
swift build -c release
.build/release/sidestorevision-install --help
```

## Usage

```sh
# Discover devices
sidestorevision-install discover

# Pair (one-time per host)
#   1. On the Vision Pro: Settings → General → Remote Devices → Pair Device
#   2. Run the command, type the PIN that appears on the headset
sidestorevision-install pair                     # auto-picks if only one device
sidestorevision-install pair --udid <UDID>       # explicit

# Install a signed SideStoreVision IPA
sidestorevision-install install path/to/SideStoreVision.ipa

# With explicit UDID
sidestorevision-install install path/to/SideStoreVision.ipa --udid <UDID>
```

## What this is wrapping

```
                ┌────────────────────────────────────┐
                │   sidestorevision-install (Swift)  │
                ├────────────────────────────────────┤
   discover ─►  │  idevice_id -l, idevice_id -n      │  (libimobiledevice)
   pair     ─►  │  idevicepair -w pair               │  (libimobiledevice)
   install  ─►  │  pymobiledevice3 apps install …    │  (pymobiledevice3)
                └────────────────────────────────────┘
```

Subprocess orchestration only, for now. When the AltSign-equivalent code is
ported into Swift (or wrapped via a sidecar) we'll add a `--apple-id` flag
to `install` that does auth + re-sign + install in one shot.

## Why CLI first

The hard parts of this product are the protocols, not the UI. Building the
CLI first means each protocol step (pair, sign, install) is independently
testable and scriptable. The eventual SwiftUI Mac app will run this CLI as
a subprocess and translate progress into a polished six-screen flow. Same
principle behind why `git` is a CLI with GUIs on top, not the other way
around.
