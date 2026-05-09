# SideStoreVisionInstaller — design notes

Working notes on the visionOS sideloading effort. Captures architectural
decisions, open questions, and findings that don't belong in commit messages.
Living document.

## What this is

A Mac CLI today, eventually a polished cross-platform GUI. Pairs a Vision Pro
over Wi-Fi, authenticates an Apple ID against Apple's GSA, mints a free
development certificate, signs an unsigned `.ipa`, and pushes it to the
headset over the lockdown installation_proxy.

End-to-end works on macOS as of 2026-05-03. See git log for the path.

## The big architectural question (unresolved)

**Phosphor distribution: SideStore-as-store vs. direct install.**

The CLI we built can install *any* signed IPA on a Vision Pro. So strictly
speaking, the "store" layer is optional for distributing a single paid app
like Phosphor. The choice depends on one technical question and one legal
concern.

### The legal angle (settled)

SideStore is AGPL-3.0. Embedding SideStore code into Phosphor would
contaminate Phosphor with AGPL — same trap that drove the Phosphor-vs-Dolphin
emulator rewrite. Distributing Phosphor *as a managed app on a device that
runs SideStore* is not a derivative work, so Phosphor stays whatever license
we want. The fork itself must remain AGPL (publish source), but apps
installed through it inherit nothing.

Conclusion: **SideStore-as-store gives us a legal firewall.** Phosphor stays
proprietary.

### The technical angle (load-bearing, not yet tested)

SideStore-on-iOS uses NetworkExtension (a fake VPN routing through localhost)
to install signed IPAs to itself, on-device, with no Mac involved after
bootstrap. Cert refresh runs in the background weekly.

If NE entitlement works the same way on visionOS:
- Mac CLI is bootstrap-only (one-time install of SideStore on the headset).
- After that, the headset fetches unsigned IPAs from a CDN, signs them
  locally with the user's stored free dev cert, and installs to itself.
- No Mac/Win/Linux in the loop after bootstrap. **This is the prize.**

If NE entitlement is silently no-op'd on xrOS:
- On-device refresh fails. The "no desktop after bootstrap" story collapses.
- Falls back to: Mac/Win/Linux daemon that re-signs and pushes weekly.

**Next test:** install SideStoreVision on the headset (already working), try
the NE-based local install of a trivial IPA, see if it actually installs.
That single test decides the architecture.

## Distribution shapes (depend on the test above)

1. **SideStore-as-store** (preferred if NE works on xrOS) — Phosphor is a
   source in our SideStore fork, gated by a license token. Headset-only after
   bootstrap. AGPL firewall in place.
2. **Direct install + Mac/Win/Linux daemon** (fallback if NE doesn't work) —
   menu-bar app on desktop auto-refreshes weekly. Requires user keep desktop
   on the same network. Worse UX, simpler architecture.
3. **In-app refresh in Phosphor itself** — hard no. Either AGPL contamination
   or a from-scratch rewrite of SideStore's refresh logic, plus the same NE
   uncertainty.

## Licensing / paywall

Two layers. Both worth doing — they target different threats.

- **In-app license check (real teeth).** Phosphor calls a license server on
  launch, validates a JWT scoped to the user's Apple ID or device UDID,
  refuses to run otherwise. This is what stops a leaked IPA from being used.
- **Signing-server gate (speed bump).** The SideStore source / signing
  endpoint refuses to mint a signed IPA without a valid license token. Adds
  friction to casual sharing; bypassable if the binary leaks. Treat as
  defense in depth, not a substitute.

Server stack: Stripe Checkout → Cloudflare Worker issues short-lived signed
JWTs → Phosphor verifies on launch. License revocation, refunds, and device
limits all flow from there.

## Cross-platform port (deliberately not started yet)

Linux/Windows ports of the installer require porting AltSign off Apple-only
infrastructure. Initial probe results below.

### Linux probe (2026-05-08)

Ran the build inside an OrbStack Ubuntu 22.04 jammy machine (auto-mounts
the macOS source tree, much cleaner than Docker for this — no Dockerfile,
no compose, just a real Linux box). Toolchain: official Swift 5.9.2 release
tarball.

System deps that worked clean: `libssl-dev`, `libimobiledevice-dev`,
`libplist-dev`, `libusbmuxd-dev`, `libcurl4-openssl-dev`.

**Pleasantly surprising:** the C/C++ portions (`ldid`, `libplist`, `ldid-core`)
compile fine on Linux. The OpenSSL.xcframework I expected to fail first
didn't even get reached.

**Actual first wall:** Objective-C compilation. corecrypto's `.m` files
hit `fatal error: 'Foundation/Foundation.h' file not found`. AltSign's
ObjC layer (the bulk of the codebase) needs a clang-importable
`Foundation.h`, which Linux Swift toolchains don't ship in a usable form
— swift-corelibs-foundation is primarily a Swift module, not a Darwin-ABI
ObjC umbrella header.

This means the Linux port is bigger than first thought. Options, in
descending order of effort:

1. **Port AltSign's ObjC layer to Swift.** Real work but the right
   long-term shape. The ObjC bits aren't doing much that Swift can't —
   they're mostly NSURLSession wrappers, NSDictionary parsing, and
   X509/PKCS12 OpenSSL bridging.
2. **Build a Linux-only thin Swift CLI** that re-implements the bits we
   need (anisette fetch, GSA-SRP, CSR submit, fetch certificate, fetch
   profile, sign with native OpenSSL, push via libimobiledevice) without
   sharing code with macOS AltSign. Faster initial results, code drift
   forever after.
3. **Run the Mac binary in a VM/Wine on Linux/Windows users' machines.**
   Hostile UX, don't.

OpenSSL.xcframework still needs replacement on Linux as a separate concern
(swap binary target for a system module map via pkg-config), but it's a
smaller item than the ObjC port.

### Container approach: tried Docker, switched to OrbStack VM

`docker/` directory exists with Dockerfile + compose for reproducibility,
but in practice an OrbStack Linux machine is dramatically simpler:

```
orbctl create ubuntu:jammy sidestore-linux
orb -m sidestore-linux bash    # drops you in a Linux shell
                               # macOS source tree is already mounted at
                               # the same path
```

No volume drama, native filesystem, ~700MB RAM, instant. Recommend the
Docker route only if you want CI reproducibility eventually. For local
iteration: VM all the way.

## What's working now (2026-05-03)

- AltSign fork at `eurobob/AltSign@visionos-support` — adds
  `ALTDeviceTypeVisionPro`, OpenSSL header symlinks for SPM, swift-tools
  bump, modern certificate-content fetch (commits 6415374 + 2395f96).
- Installer at `SideStoreVisionInstaller/` — pulls AltSign from the fork
  via SPM, runs full pair → auth → cert → sign → install pipeline.
- Verified end-to-end install of `SideStoreVision-unsigned.ipa` to a real
  Vision Pro using only an Apple ID, free dev account.

## Open questions / next moves

- [ ] **NE-on-visionOS test** (decides architecture).
- [ ] Linux build probe via Docker (this branch).
- [ ] Define Phosphor's license-server contract (JWT shape, scopes,
  revocation).
- [ ] Decide whether to add a SwiftUI Mac wrapper around the CLI now or
  after the NE test.
- [ ] Audit what gets logged at INFO level — `[AltSign]` diagnostic NSLog in
  `ALTCertificate.initWithResponseDictionary` is verbose and now expected;
  consider quieting it once we trust the modern flow in production.
