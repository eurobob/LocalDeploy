import Darwin
import Foundation
import LocalDeployCore

struct OnDeviceBuildEngine {
    private let fileManager = FileManager.default
    private let runtimeStore = CompilerRuntimeStore()
    private let runtimeInvoker = CompilerRuntimeInvoker()
    private let ipaArchiveWriter = IPAArchiveWriter()

    func build(from archive: ImportedArchiveSummary) throws -> OnDeviceBuildResult {
        let startedAt = Date()
        let buildDirectory = try makeBuildDirectory(for: archive)
        var stages: [OnDeviceBuildStage] = []

        stages.append(
            .succeeded(
                "Source ZIP",
                "Using extracted workspace at \(archive.extractedURL.lastPathComponent)."
            )
        )

        let projectURL = try selectedProjectURL(from: archive)
        let project = try XcodeProjectParser().parseProject(at: projectURL)
        guard let target = project.targets.first else {
            throw OnDeviceBuildError.noAppTarget
        }

        let swiftSources = swiftSourceFiles(for: target, projectURL: projectURL)
        let projectRoot = projectURL.deletingLastPathComponent()
        stages.append(
            .succeeded(
                "Build Plan",
                "\(project.name) / \(target.name), \(swiftSources.count) Swift files."
            )
        )

        let appURL = buildDirectory
            .appendingPathComponent("Build", isDirectory: true)
            .appendingPathComponent("\(target.productName).app", isDirectory: true)
        let executableURL = appURL.appendingPathComponent(target.productName)
        let planURL = buildDirectory.appendingPathComponent("build-plan.json")
        let diagnosticsURL = buildDirectory.appendingPathComponent("compiler-diagnostics.txt")
        try fileManager.createDirectory(at: appURL, withIntermediateDirectories: true)
        try writeBuildPlan(
            projectURL: projectURL,
            target: target,
            swiftSources: swiftSources,
            appURL: appURL,
            to: buildDirectory
        )
        try stageAppBundle(projectURL: projectURL, target: target, appURL: appURL)
        stages.append(
            .succeeded(
                "App Bundle",
                "Created \(appURL.lastPathComponent) with Info.plist and PkgInfo."
            )
        )

        var ipaURL: URL?
        if let runtime = runtimeStore.currentRuntime() {
            stages.append(
                runtime.platform.canLoadInCurrentProcess
                    ? .succeeded(
                        "Compiler Backend",
                        "\(runtime.executableURL.lastPathComponent) is \(runtime.platform.platformName) \(runtime.platform.minimumOS)."
                    )
                    : .blocked(
                        "Compiler Backend",
                        "\(runtime.executableURL.lastPathComponent) is \(runtime.platform.platformName), not loadable here."
                    )
            )

            if runtime.platform.canLoadInCurrentProcess {
                let compileResult = runtimeInvoker.compile(
                    runtime: runtime,
                    planURL: planURL,
                    workspaceURL: projectRoot,
                    appBundleURL: appURL,
                    diagnosticsURL: diagnosticsURL
                )

                switch compileResult {
                case let .succeeded(message):
                    stages.append(.succeeded("Compile", message))
                case let .blocked(message):
                    stages.append(.blocked("Compile", message))
                case let .failed(message):
                    stages.append(.failed("Compile", message))
                }
            }
        } else {
            stages.append(
                .blocked(
                    "Compiler Backend",
                    "This build does not include a visionOS-callable Swift compiler backend yet."
                )
            )
        }

        if fileManager.fileExists(atPath: executableURL.path) {
            let packagedIPAURL = buildDirectory.appendingPathComponent("\(target.productName).ipa")
            try ipaArchiveWriter.writeIPA(appBundleURL: appURL, to: packagedIPAURL)
            ipaURL = packagedIPAURL
            stages.append(
                .succeeded(
                    "Package",
                    "Created \(packagedIPAURL.lastPathComponent)."
                )
            )
            stages.append(
                .blocked(
                    "Sign And Install",
                    "Compiled IPA exists; SideStore signing/install handoff is next."
                )
            )
        }

        return OnDeviceBuildResult(
            startedAt: startedAt,
            status: .blocked,
            projectName: project.name,
            targetName: target.name,
            bundleIdentifier: target.bundleIdentifier,
            buildDirectory: buildDirectory,
            appBundleURL: appURL,
            ipaURL: ipaURL,
            stages: stages
        )
    }

    private func makeBuildDirectory(for archive: ImportedArchiveSummary) throws -> URL {
        let supportDirectory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let buildsDirectory = supportDirectory.appendingPathComponent("BuildProducts", isDirectory: true)
        try fileManager.createDirectory(at: buildsDirectory, withIntermediateDirectories: true)

        let timestamp = ISO8601DateFormatter()
            .string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let baseName = archive.originalFilename.replacingOccurrences(of: ".zip", with: "")
        let buildDirectory = buildsDirectory.appendingPathComponent("\(baseName)-\(timestamp)", isDirectory: true)
        try fileManager.createDirectory(at: buildDirectory, withIntermediateDirectories: true)
        return buildDirectory
    }

    private func selectedProjectURL(from archive: ImportedArchiveSummary) throws -> URL {
        guard let project = archive.projects.first else {
            throw OnDeviceBuildError.noXcodeProject
        }
        return archive.extractedURL.appendingPathComponent(project.relativePath, isDirectory: true)
    }

    private func swiftSourceFiles(for target: XcodeAppTarget, projectURL: URL) -> [String] {
        if !target.swiftSourceFiles.isEmpty {
            return target.swiftSourceFiles
        }

        let projectRoot = projectURL.deletingLastPathComponent()
        guard let enumerator = fileManager.enumerator(
            at: projectRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return enumerator
            .compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
            .map { relativePath(from: projectRoot, to: $0) }
            .sorted()
    }

    private func writeBuildPlan(
        projectURL: URL,
        target: XcodeAppTarget,
        swiftSources: [String],
        appURL: URL,
        to buildDirectory: URL
    ) throws {
        let projectRoot = projectURL.deletingLastPathComponent()
        let swiftLanguageVersion = target.swiftVersion.split(separator: ".").first.map(String.init)
            ?? target.swiftVersion
        let sourcePaths = swiftSources.map {
            projectRoot.appendingPathComponent($0).path
        }
        let snapshot = OnDeviceBuildPlanSnapshot(
            projectPath: projectURL.lastPathComponent,
            projectRootPath: projectRoot.path,
            targetName: target.name,
            productName: target.productName,
            executableName: target.productName,
            moduleName: target.moduleName,
            bundleIdentifier: target.bundleIdentifier,
            deploymentTarget: target.deploymentTarget,
            swiftVersion: target.swiftVersion,
            swiftLanguageVersion: swiftLanguageVersion,
            targetTriple: "arm64-apple-xros\(target.deploymentTarget)",
            appBundlePath: appURL.path,
            swiftSourceFiles: swiftSources,
            swiftSourcePaths: sourcePaths
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)
        try data.write(to: buildDirectory.appendingPathComponent("build-plan.json"), options: [.atomic])
        try swiftSources
            .joined(separator: "\n")
            .appending("\n")
            .write(
                to: buildDirectory.appendingPathComponent("sources.txt"),
                atomically: true,
                encoding: .utf8
            )
    }

    private func stageAppBundle(projectURL: URL, target: XcodeAppTarget, appURL: URL) throws {
        let projectRoot = projectURL.deletingLastPathComponent()
        let infoPlistURL = target.infoPlistPath.map {
            projectRoot.appendingPathComponent($0)
        }
        let plistData: Data

        if let infoPlistURL, fileManager.fileExists(atPath: infoPlistURL.path) {
            plistData = try Data(contentsOf: infoPlistURL)
        } else {
            plistData = try PropertyListSerialization.data(
                fromPropertyList: [String: Any](),
                format: .xml,
                options: 0
            )
        }

        var format = PropertyListSerialization.PropertyListFormat.xml
        let plist = try PropertyListSerialization.propertyList(
            from: plistData,
            options: [],
            format: &format
        )
        var info = plist as? [String: Any] ?? [:]
        info["CFBundleDevelopmentRegion"] = "en"
        info["CFBundleDisplayName"] = target.displayName
        info["CFBundleExecutable"] = target.productName
        info["CFBundleIdentifier"] = target.bundleIdentifier
        info["CFBundleInfoDictionaryVersion"] = "6.0"
        info["CFBundleName"] = target.productName
        info["CFBundlePackageType"] = "APPL"
        info["CFBundleShortVersionString"] = target.marketingVersion
        info["CFBundleSupportedPlatforms"] = ["XROS"]
        info["CFBundleVersion"] = target.buildNumber
        info["MinimumOSVersion"] = target.deploymentTarget
        info["UIDeviceFamily"] = [7]

        let output = try PropertyListSerialization.data(
            fromPropertyList: info,
            format: .xml,
            options: 0
        )
        try output.write(to: appURL.appendingPathComponent("Info.plist"), options: [.atomic])
        try Data("APPL????".utf8).write(to: appURL.appendingPathComponent("PkgInfo"), options: [.atomic])
    }

    private func relativePath(from rootURL: URL, to url: URL) -> String {
        let rootPath = rootURL.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(rootPath + "/") {
            return String(path.dropFirst(rootPath.count + 1))
        }
        return url.lastPathComponent
    }
}

struct OnDeviceBuildPlanSnapshot: Codable, Equatable {
    var projectPath: String
    var projectRootPath: String
    var targetName: String
    var productName: String
    var executableName: String
    var moduleName: String
    var bundleIdentifier: String
    var deploymentTarget: String
    var swiftVersion: String
    var swiftLanguageVersion: String
    var targetTriple: String
    var appBundlePath: String
    var swiftSourceFiles: [String]
    var swiftSourcePaths: [String]
}

struct OnDeviceBuildResult: Equatable {
    var startedAt: Date
    var status: OnDeviceBuildStatus
    var projectName: String
    var targetName: String
    var bundleIdentifier: String
    var buildDirectory: URL
    var appBundleURL: URL
    var ipaURL: URL?
    var stages: [OnDeviceBuildStage]
}

enum OnDeviceBuildStatus: Equatable {
    case succeeded
    case blocked
    case failed
}

struct OnDeviceBuildStage: Identifiable, Equatable {
    var id = UUID()
    var title: String
    var state: OnDeviceBuildStageState
    var detail: String

    static func succeeded(_ title: String, _ detail: String) -> OnDeviceBuildStage {
        OnDeviceBuildStage(title: title, state: .succeeded, detail: detail)
    }

    static func blocked(_ title: String, _ detail: String) -> OnDeviceBuildStage {
        OnDeviceBuildStage(title: title, state: .blocked, detail: detail)
    }

    static func failed(_ title: String, _ detail: String) -> OnDeviceBuildStage {
        OnDeviceBuildStage(title: title, state: .failed, detail: detail)
    }
}

enum OnDeviceBuildStageState: Equatable {
    case succeeded
    case blocked
    case failed
}

enum OnDeviceBuildState: Equatable {
    case idle
    case building
    case ready
    case failed(String)
}

enum OnDeviceBuildError: LocalizedError {
    case noImportedArchive
    case noXcodeProject
    case noAppTarget

    var errorDescription: String? {
        switch self {
        case .noImportedArchive:
            "Import a repository ZIP before building."
        case .noXcodeProject:
            "The imported repository does not contain an Xcode project."
        case .noAppTarget:
            "The Xcode project does not contain an app target."
        }
    }
}
