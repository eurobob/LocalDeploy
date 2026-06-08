# Full App Deployment Track

LocalDeploy's primary goal inside this SideStore-derived visionOS app is full app deployment:

```text
Xcode project repo
  -> build plan
  -> compile native visionOS app
  -> bundle .app
  -> sign/provision
  -> package Payload/*.app as .ipa
  -> install through the existing device-side path
```

Plugin/dylib loading is useful research, but it is secondary. It can support playground-like iteration or host-runtime experiments, but it does not replace standalone app deployment.

## Current Proof

The generic direct builder can parse a simple `.xcodeproj`, collect the app target's Swift files and build settings, then build a full app bundle without `xcodebuild`.

Run:

```sh
scripts/localdeploy/direct-build-xcodeproj.sh /Users/rob/work/projects/HighwayCrossingFrog/HighwayCrossingFrog.xcodeproj \
  --target HighwayCrossingFrog \
  --mode simulator \
  --bundle-id com.highwaycrossingfrog.direct
```

For a real-platform artifact:

```sh
scripts/localdeploy/direct-build-xcodeproj.sh /Users/rob/work/projects/HighwayCrossingFrog/HighwayCrossingFrog.xcodeproj \
  --target HighwayCrossingFrog \
  --mode device \
  --bundle-id com.highwaycrossingfrog.direct
```

The simulator output installs and launches in the Apple Vision Pro simulator. The device output is an `arm64` Mach-O with `LC_BUILD_VERSION` platform `XROS`, but is still ad hoc signed unless signing environment variables are provided.

## Builder Pieces

- `XcodeProjectParser` reads `project.pbxproj` with Foundation's OpenStep property-list parser.
- `LocalDeployBuilder` contains the reusable Swift package and the `localdeploy-build-plan` executable.
- `scripts/localdeploy/direct-build-xcodeproj.sh` uses the plan to call `swiftc`, create the `.app` bundle, sign, and zip an IPA-shaped artifact.

## What Is Still Missing

- Real developer signing and entitlement generation.
- Provisioning profile validation and embedding.
- Asset catalogs, resources, app icons, localized strings, storyboards, and Metal files.
- Swift package dependencies.
- Framework targets and nested code signing.
- A compiler/linker implementation that can run inside the visionOS app process.

The next full-deployment milestone should be real signing/provisioning for the generic device-mode IPA.
