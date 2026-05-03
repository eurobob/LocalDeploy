// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SideStoreVisionInstaller",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "sidestorevision-install", targets: ["SideStoreVisionInstaller"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.4.0"),
        // eurobob/AltSign fork — visionos-support branch contains the
        // ALTDeviceTypeVisionPro additions and the standalone-SPM build fix.
        // For active local iteration on AltSign itself, swap this for:
        //   .package(path: "../../AltSign")
        // and ensure ../../AltSign is on the visionos-support branch.
        .package(url: "https://github.com/eurobob/AltSign", branch: "visionos-support")
    ],
    targets: [
        .executableTarget(
            name: "SideStoreVisionInstaller",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "AltSign-Dynamic", package: "AltSign")
            ]
        )
    ]
)
