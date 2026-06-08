// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LocalDeploy",
    platforms: [
        .macOS(.v14),
        .visionOS(.v1)
    ],
    products: [
        .library(name: "LocalDeployCore", targets: ["LocalDeployCore"]),
        .executable(name: "localdeploy-build-plan", targets: ["LocalDeployBuildPlan"])
    ],
    targets: [
        .target(name: "LocalDeployCore"),
        .executableTarget(
            name: "LocalDeployBuildPlan",
            dependencies: ["LocalDeployCore"]
        ),
        .testTarget(
            name: "LocalDeployCoreTests",
            dependencies: ["LocalDeployCore"]
        )
    ]
)
