# LocalDeploy Migration

This repository is the fresh SideStore-derived home for LocalDeploy. The first migration keeps the proven builder pieces intact and testable while we wire them into the visionOS app and SideStore install pipeline.

## Migrated Pieces

- `LocalDeployBuilder`: Swift package containing deployment manifests, planning, Xcode project parsing, and the `localdeploy-build-plan` executable.
- `scripts/localdeploy/direct-build-xcodeproj.sh`: host-side proof script that compiles a simple visionOS Xcode project with `swiftc`, bundles an `.app`, signs it, and packages an IPA-shaped artifact.
- `docs/localdeploy`: copied experiment notes and current full-app deployment architecture.

## Current Boundary

The builder is in this repo, but it is still a host-verifiable migration slice. The next step is to expose the same build-plan model inside the SideStoreVision app target, then connect artifact output to the existing SideStore signing/provisioning/install machinery.

The product direction is one visionOS app that builds and installs. Dylib/plugin loading remains secondary research, not the deployment target.
