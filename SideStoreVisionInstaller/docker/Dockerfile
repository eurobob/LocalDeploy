# Linux build probe for SideStoreVisionInstaller.
#
# Goal: surface what breaks first when trying to compile the installer
# under Swift on Linux. Not a finished port — a diagnostic.
#
# Expected to fail somewhere in AltSign because:
#   - AltSign's `OpenSSL` target is a binaryTarget pointing at
#     OpenSSL.xcframework, which only contains Apple-platform slices.
#   - swift-corelibs-foundation has gaps vs. Apple Foundation.
# When it fails, capture the exact error in NOTES.md and treat as the
# scope of the cross-platform port.

FROM swift:5.9-jammy

RUN apt-get update && apt-get install -y --no-install-recommends \
    pkg-config \
    libssl-dev \
    libimobiledevice-dev \
    libplist-dev \
    libusbmuxd-dev \
    libcurl4-openssl-dev \
    zlib1g-dev \
    libxml2-dev \
    git \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work

# We intentionally don't COPY sources here — the compose file mounts them
# read-write so iteration cycles don't require rebuilding the image.

CMD ["bash"]
