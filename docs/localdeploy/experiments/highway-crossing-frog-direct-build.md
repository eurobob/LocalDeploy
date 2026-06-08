# HighwayCrossingFrog Direct Build Experiment

Date: 2026-06-08

Question: can we build a simple visionOS Xcode project without invoking `xcodebuild`?

Result: yes, for this small project.

## What Worked

HighwayCrossingFrog has 19 Swift source files, no Swift packages, no asset catalog resources, and a small `Info.plist`.

The first version of this experiment was hard-coded for HighwayCrossingFrog. The current version uses the generic Xcode project parser and direct builder:

```sh
scripts/localdeploy/direct-build-xcodeproj.sh /Users/rob/work/projects/HighwayCrossingFrog/HighwayCrossingFrog.xcodeproj \
  --target HighwayCrossingFrog \
  --mode simulator \
  --bundle-id com.highwaycrossingfrog.direct
```

The experiment calls `swiftc` directly with the visionOS SDK target:

```sh
scripts/localdeploy/direct-build-highway-crossing-frog.sh simulator
```

That produces:

```text
Experiments/HighwayCrossingFrogDirect/Build/HighwayCrossingFrog.app
Experiments/HighwayCrossingFrogDirect/HighwayCrossingFrogDirect.ipa
```

The direct-built simulator app installed and launched in the Apple Vision Pro 4K simulator:

```sh
xcrun simctl install F23CD125-BCEB-4B8A-A7A7-32C5E803B6AE Experiments/HighwayCrossingFrogDirect/Build/HighwayCrossingFrog.app
xcrun simctl launch F23CD125-BCEB-4B8A-A7A7-32C5E803B6AE com.highwaycrossingfrog.direct
```

A screenshot confirmed the app was visible and running.

## Device SDK Artifact

This also works for the device SDK:

```sh
scripts/localdeploy/direct-build-highway-crossing-frog.sh device
```

That produces an arm64 Mach-O with `LC_BUILD_VERSION` platform `XROS`, packaged as:

```text
Experiments/HighwayCrossingFrogDirectDevice/HighwayCrossingFrogDirectDevice.ipa
```

This artifact is only ad hoc signed. Real hardware installation still needs a proper developer signature, provisioning profile, entitlements, and a bundle identifier/profile match.

## What This Proves

The Xcode project format is not the magic part for simple apps. A tiny "Xcode-lite" builder can:

- collect Swift source files
- invoke the Swift compiler directly
- generate an app bundle plist
- sign the bundle ad hoc
- zip `Payload/*.app` into an IPA-shaped artifact

## What This Does Not Prove

This does not prove a stock visionOS app can run the compiler itself. `Foundation.Process` is not available to xrsimulator-targeted app code, so a visionOS app cannot simply spawn `swiftc` or `xcodebuild`.

The path toward on-device build would need one of:

- compiler/linker libraries callable in-process from a visionOS app
- a ported compiler runtime exposed through an allowed API shape
- a remote/host builder that performs the direct build and returns the signed artifact

## Next Experiments

- Replace the hard-coded file collection with `.xcodeproj` parsing.
- Add asset catalog and resource handling.
- Swap ad hoc signing for real device signing.
- Try a stripped compiler-as-library probe instead of `Process`.
