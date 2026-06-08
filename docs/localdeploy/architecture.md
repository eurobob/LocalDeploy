# LocalDeploy Architecture

LocalDeploy is the build/deploy feature inside this SideStore-derived visionOS app. It pulls deployment intent from a Git branch and produces or retrieves a signed full app deployment for the existing installer path.

The runtime target is visionOS. A Mac can still be used for development tests, but the product design does not depend on shelling out to `git`, `xcodebuild`, or `xcrun` from the device.

## First Runtime Slice

```text
Git branch
  -> Xcode project + localdeploy.json
  -> LocalDeploy build plan
  -> .app/.ipa artifact
  -> installer bridge
```

The first implementation fetches a deployment manifest over HTTPS. For GitHub origins, it can derive a raw manifest URL. For self-hosted Git origins, provide a raw content base URL that maps `base/branch/path` to the manifest content.

## Deployment Modes

- `signedIPA`: the branch points at an already signed `.ipa`. This is the nearest match for a SideStore-style installer that can consume signed IPA URLs.
- `remoteBuild`: the branch asks a builder service to build and sign the app. The builder can run on a Mac today or become a non-Mac orchestration endpoint later.
- `localBuild`: reserved for an on-device compiler/toolchain path. This is intentionally modeled but not implemented yet.

Plugin or dylib delivery may become a playground/runtime mode, but it is not the primary LocalDeploy deployment target.

## Git On visionOS

There is no app-sandbox-friendly `/usr/bin/git` path on visionOS. Full branch checkout needs one of these adapters:

- A pure Swift implementation of Git Smart HTTP and packfile checkout.
- A visionOS build of libgit2 with HTTPS transport.
- A small source gateway on the Git server that exposes branch trees and blobs over ordinary HTTPS.

The current manifest fetch path is the smallest useful step toward that without pretending the full checkout problem is solved.

## Installer Bridge

LocalDeploy's builder path is migrated here, but it is not wired to the SideStore install pipeline yet. The next project step is to connect its full-app artifact output to the in-app signing/provisioning/install code.
