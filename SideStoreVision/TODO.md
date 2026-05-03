# SideStoreVision — TODO

Deferred work parked here intentionally. Order is a recommendation, not a hard
sequence — some can land in parallel.

## UI shell

- **App Detail screen.** Tapping an `AppCard` in `BrowseView` is currently a
  no-op. Add `NavigationLink` (or `.sheet`/window-group) → detail platter with
  screenshots gallery, full description, version history, and an Install
  button (the button can stay disabled / no-op until the install pipeline is
  wired). Pull the data straight from the existing `StoreApp` model.

- **My Apps tab.** Replace the placeholder with a real list of installed apps.
  Until `AltStoreCore` is wired in there's no Core Data, so this depends on
  the wiring decision below; an interim mock list is OK.

- **Sources tab.** Manage the set of source feeds. Persist URLs in App Group
  `UserDefaults`, fetch each in parallel, aggregate into Browse. Ship the
  SideStore Offical source as default; offer the trustedapps.json list as
  add-suggestions. Add/remove flow with a simple form sheet.

- **Settings tab.** Account (Apple ID), tunnel/VPN status (later), refresh
  schedule, anisette server selection, diagnostics export.

## Architecture

- **AltStoreCore wiring decision.** SideStoreVision currently ships with a
  local `Source`/`StoreApp` model duplicating what `AltStoreCore` already
  provides on iOS. Two viable paths:
  1. Reference `AltStore.xcodeproj` from `SideStoreVision.xcodeproj` and add
     `xros` + `xrsimulator` to `AltStoreCore.framework`'s `SUPPORTED_PLATFORMS`
     (one-line additive edit on the iOS project — but it does touch their
     pbxproj, so worth checking with upstream first).
  2. Mirror the `AltStoreCore` target inside `SideStoreVision.xcodeproj` with
     its own `fileSystemSynchronizedRootGroup` pointing at `../AltStoreCore`
     and `../Shared`. Truly zero edits to the iOS project; some duplication
     in target settings.
  Roxas + minimuxer + em_proxy come along for the ride either way; their
  `TARGET_OS_VISION` / `cfg(target_os = "visionos")` patches are already
  understood from the prior session and can be re-applied additively.

- **Install / refresh pipeline.** Wire `AppManager`, `AuthenticationOperation`,
  `ResignAppOperation`, `InstallAppOperation`, `RefreshAppOperation` into the
  visionOS UI once `AltStoreCore` is shared. Tunnel side (em_proxy + minimuxer
  with xrOS slices) was prototyped in the prior session — reapply additively
  when needed.

## Polish

- **App icons.** Replace the empty 3-layer placeholder with real artwork
  (Front/Middle/Back PNGs) so the visionOS Home View tile isn't blank.

- **Source decoder hardening.** The permissive date decoder catches the four
  formats currently in `apps-v2.json`. Worth fuzz-testing against the
  community sources in `trustedapps.json` before going wide; surface the
  failing source with a dismissible inline banner instead of replacing the
  whole Browse tab with an error state.

- **Localization.** All strings are hard-coded English. `SWIFT_EMIT_LOC_STRINGS
  = YES` is already on; once the UI stabilizes, run the strings extraction.

- **Telemetry / logging.** No `OSLog` usage yet. Add a structured logger
  matching what the iOS app does (`Logger.sideload`, `Logger.main`, etc.).
