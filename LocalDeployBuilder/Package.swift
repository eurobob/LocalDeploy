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
        .library(name: "CompilerCore", type: .dynamic, targets: ["CompilerCore"]),
        .executable(name: "CompilerHelperProbe", targets: ["CompilerHelperProbe"]),
        .executable(name: "localdeploy-build-plan", targets: ["LocalDeployBuildPlan"])
    ],
    targets: [
        .target(name: "LocalDeployCore"),
        .target(name: "CompilerCore"),
        .executableTarget(name: "CompilerHelperProbe"),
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
