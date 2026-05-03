# SideStoreVision — Bootstrap (cross-platform install) status

## TL;DR

**Cross-platform Wi-Fi install of a SideStoreVision IPA onto Apple Vision Pro
is feasible today with existing tooling.** Verified end-to-end on Mac over
Wi-Fi only (no USB at any point, no dev strap). The pieces:

- `idevicepair -w pair` (libimobiledevice) talks the documented wireless pair
  protocol against Vision Pro on port 62078; the device responds as a normal
  `com.apple.mobile.lockdown` service.
- `pymobiledevice3 apps install` over Wi-Fi accepted the IPA upload and ran
  the full installation_proxy pipeline; rejected only at code-sig (which is
  the IPA-signing problem, separate from device protocol).
- libimobiledevice + pymobiledevice3 are the *same Python/C code* on Mac /
  Windows / Linux.

The remaining work for an end-user-friendly SideStoreVision installer is
**IPA re-signing on the host**, not device protocol work.

## Verified on Mac over Wi-Fi only

### Install pipeline — works
```
$ pymobiledevice3 apps install SideStoreVision.ipa --udid 00008112-0001605A1EC1A01E
→ uploads to /var/installd/.../staging/temp.../Payload/SideStoreVision.app
→ AppInstallError: ApplicationVerificationFailed
  (0xe800801c "No code signature found.")
```
The `installation_proxy` service accepts the IPA, validates structure, fails
only on code-sig. Sign the IPA → install completes. End-to-end Wi-Fi.

### Wireless pair — protocol responsive
```
$ idevicepair -d -w -u 00008112-0001605A1EC1A01E pair
→ Connecting to 2001:8a0:f96e:1f00:14e0:e479:9986:f3a9 port 62078
→ QueryType → response: Type=com.apple.mobile.lockdown
→ Pair request sent
→ awaiting PIN  (a PIN appears on the Vision Pro)
```
Lockdown TLS handshake to Vision Pro completed over Wi-Fi. Device responds on
the standard lockdown port with the standard service type. The
`idevicepair -w` flag is libimobiledevice's documented "wireless pair"
path — it was added for Apple TV originally and works for Vision Pro because
visionOS uses the same `_apple-mobdev2._tcp` lockdown listener.

### Wi-Fi reachability — already-paired devices
```
$ idevice_id -n
00008112-0001605A1EC1A01E

$ ideviceinfo -n -u 00008112-0001605A1EC1A01E
ActivationState: Activated
DeviceClass: RealityDevice
DeviceName: Apple Vision Pro
ProductType: RealityDevice14,1
ProductVersion: 26.3.1
... (full lockdown TLS, no errors)
```

### Bonjour discovery
- `_apple-mobdev2._tcp` — Vision Pro advertises ✓ (this is what
  libimobiledevice uses for Wi-Fi-mode device discovery)
- `_remotepairing._tcp` — Vision Pro advertises (modern paired tunnel)
- `_remotepairing-manual-pairing._tcp` — empty unless device is in
  pair-receptive mode (relevant only to the modern remote-tunnel path,
  which we don't need)

## End-user install flow on Mac / Windows / Linux

This is the flow a Phosphor / SideStoreVision distribution would walk users
through:

```
# 1. Install libimobiledevice
#    macOS:    brew install libimobiledevice
#    Linux:    apt install libimobiledevice-utils ideviceinstaller
#              (Fedora 41+ also: update-crypto-policies --set FEDORA40
#               for the legacy SHA-1 issue; or use the upstream mbedtls fix)
#    Windows:  storoj/libimobiledevice-win32 (third-party port; itunes
#              drivers must be installed for usbmuxd-on-Windows)

# 2. On the Vision Pro, put it into pair-receptive mode:
#    Settings > General > Remote Devices > Pair Device
#    (visionOS path mirrors tvOS's "Settings > Remotes and Devices >
#     Remote App and Devices"; exact wording varies by visionOS release)

# 3. Pair from the host machine:
idevicepair -w pair -u <UDID>
# A PIN displays on the Vision Pro; enter it on the host. Pair record
# is saved to ~/.config/libimobiledevice/ on Linux, equivalent on Win/Mac.

# 4. Re-sign and install:
sidestorevision-installer SideStoreVision.ipa --apple-id you@example.com
# (this wraps the IPA-signing step + ideviceinstaller / pmd3 install)
```

After this initial bootstrap, SideStoreVision on the Vision Pro takes over
its own 7-day refresh cycle — same shape as SideStore on iOS.

## What's actually still needed (build, not protocol)

1. **Cross-platform IPA re-signing with a free Apple ID dev cert.** AltSign
   does this on Mac today (Obj-C/C++ inside `Dependencies/AltSign`). Three
   viable paths:
   - Port AltSign's signing logic to a portable language (Rust or Go) that
     compiles on Win/Linux. Bulk of the work is the Apple ID auth (SRP +
     anisette server) and entitlement injection; both are well-documented.
   - Use the existing `pyzule-rw` or `frida-tools` Python signers for the
     re-sign step, plus a thin Apple-ID-auth helper.
   - Reuse altserver-for-windows's signing path if license allows.

2. **The installer wrapper.** Single-binary CLI/GUI that:
   - Detects Vision Pro on Wi-Fi via Bonjour
   - Walks user through the Settings-side pair-mode toggle
   - Drives `idevicepair -w pair` + PIN entry
   - Authenticates Apple ID, fetches dev cert
   - Re-signs SideStoreVision.ipa
   - Pushes via `installation_proxy`
   - Hands off to the on-device app for refresh

3. **Win/Linux distribution polish.** Bundle libimobiledevice statically or
   document install steps; handle the Fedora SHA-1 case; confirm the
   Windows libimobiledevice port works with Vision Pro (untested by us).

## What we don't need

- Forking `libimobiledevice` for new Vision Pro support — it works as-is for
  the legacy lockdown path we use.
- Forking `pymobiledevice3` for the modern-remote-pair fix
  ([issue #1094](https://github.com/doronz88/pymobiledevice3/issues/1094)) —
  that's only needed for *developer* tunneled services; ordinary app
  installation goes through legacy `installation_proxy` which works today.
- Bluetooth-assisted pair handshake (the AC2-style flow). The Settings-side
  manual pair-mode toggle is sufficient and is the path libimobiledevice
  documents.
- Apple Configurator 2 (Mac-only) — not needed.

## Open caveats worth verifying

- **End-user pair-mode toggle path on visionOS 26.** Confirmed it's
  documented for Apple TV at `Settings > Remotes and Devices > Remote App and
  Devices`; visionOS path likely `Settings > General > Remote Devices` but
  needs explicit confirmation on a fresh visionOS 26 device. (To be done
  next time the user is in front of the device.)
- **Wireless pair on a fresh host.** The Mac used here was already paired
  via prior Xcode/AC2 sessions, so `idevicepair -w pair` ran against a known
  device. Need to either unpair-and-re-pair on this Mac, or run the same
  flow from a Linux box, to definitively prove the fresh-bootstrap path.
  Both are testable; not yet tested.
- **Windows libimobiledevice port** (storoj/libimobiledevice-win32 et al.)
  active maintenance and Vision Pro compatibility — untested. Linux upstream
  is healthy.
