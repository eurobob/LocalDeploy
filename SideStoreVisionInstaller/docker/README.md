# Linux build probe

Diagnostic environment for trying to compile the installer on Linux. This
is **not** a finished cross-platform port — it's the cheapest way to find
out what breaks first.

## Prerequisites

You need a container runtime on the Mac. Recommended (in order):

1. **OrbStack** — `brew install orbstack` then launch it. Fastest, lowest
   overhead on Apple Silicon, free for personal use, ships a `docker` CLI.
2. **Docker Desktop** — fine, slower, also fine.
3. **Colima** — `brew install colima docker docker-compose && colima start` —
   if you want CLI-only.

## Running

From the repo root:

```bash
docker compose -f SideStoreVisionInstaller/docker/docker-compose.yml run --rm build
```

You'll land at a bash prompt inside an Ubuntu 22.04 container with Swift
5.9 and the system libimobiledevice / OpenSSL dev packages installed.

Inside the container:

```bash
cd /work/installer
swift build 2>&1 | tee /work/build.log
```

## What we expect to fail

`AltSign` declares its `OpenSSL` target as a `binaryTarget` pointing at
`OpenSSL.xcframework`, which only contains Apple-platform slices
(`macos-arm64_x86_64`, `ios-arm64`, `xros-arm64`, etc.). On Linux, SPM
won't find a usable slice and the link step will fail before we even get
to ObjC compilation.

When this happens it's a feature, not a bug — capture the exact failure
mode in `NOTES.md` and treat it as the scope of the port.

## Why no USB / install testing here

Docker Desktop on Mac doesn't pass USB devices through to containers, and
even if it did, the Vision Pro pairs over Wi-Fi via Bonjour which won't
traverse the container's NAT cleanly. This probe is for **build
verification only** — running the installer against a real headset stays
on the host.
