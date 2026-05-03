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
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.4.0")
    ],
    targets: [
        .executableTarget(
            name: "SideStoreVisionInstaller",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        )
    ]
)
