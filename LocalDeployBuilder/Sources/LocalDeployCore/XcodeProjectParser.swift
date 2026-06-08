import Foundation

public struct XcodeProject: Codable, Equatable, Sendable {
    public var name: String
    public var projectDirectory: String
    public var targets: [XcodeAppTarget]

    public init(name: String, projectDirectory: String, targets: [XcodeAppTarget]) {
        self.name = name
        self.projectDirectory = projectDirectory
        self.targets = targets
    }
}

public struct XcodeAppTarget: Codable, Equatable, Sendable {
    public var name: String
    public var productName: String
    public var moduleName: String
    public var bundleIdentifier: String
    public var displayName: String
    public var infoPlistPath: String?
    public var deploymentTarget: String
    public var supportedPlatforms: [String]
    public var targetedDeviceFamily: [Int]
    public var marketingVersion: String
    public var buildNumber: String
    public var swiftVersion: String
    public var swiftSourceFiles: [String]

    public init(
        name: String,
        productName: String,
        moduleName: String,
        bundleIdentifier: String,
        displayName: String,
        infoPlistPath: String?,
        deploymentTarget: String,
        supportedPlatforms: [String],
        targetedDeviceFamily: [Int],
        marketingVersion: String,
        buildNumber: String,
        swiftVersion: String,
        swiftSourceFiles: [String]
    ) {
        self.name = name
        self.productName = productName
        self.moduleName = moduleName
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.infoPlistPath = infoPlistPath
        self.deploymentTarget = deploymentTarget
        self.supportedPlatforms = supportedPlatforms
        self.targetedDeviceFamily = targetedDeviceFamily
        self.marketingVersion = marketingVersion
        self.buildNumber = buildNumber
        self.swiftVersion = swiftVersion
        self.swiftSourceFiles = swiftSourceFiles
    }
}

public struct XcodeProjectParser: Sendable {
    public init() {}

    public func parseProject(at xcodeprojURL: URL, configuration: String = "Debug") throws -> XcodeProject {
        let projectFileURL = xcodeprojURL.appendingPathComponent("project.pbxproj")
        let data = try Data(contentsOf: projectFileURL)
        var format = PropertyListSerialization.PropertyListFormat.openStep
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)

        guard
            let root = plist as? [String: Any],
            let objects = root["objects"] as? [String: Any],
            let rootObjectID = root["rootObject"] as? String,
            let rootObject = objects[rootObjectID] as? [String: Any]
        else {
            throw XcodeProjectParserError.invalidProjectFile
        }

        let projectDirectory = xcodeprojURL.deletingLastPathComponent()
        let fileReferencePaths = makeFileReferencePaths(rootObject: rootObject, objects: objects)
        let projectBuildSettings = buildSettings(
            forConfigurationList: rootObject["buildConfigurationList"] as? String,
            configuration: configuration,
            objects: objects
        )

        let targets = objects.compactMap { _, value -> [String: Any]? in
            guard
                let object = value as? [String: Any],
                object["isa"] as? String == "PBXNativeTarget",
                object["productType"] as? String == "com.apple.product-type.application"
            else {
                return nil
            }

            return object
        }

        let appTargets = try targets.map { targetObject in
            try parseAppTarget(
                targetObject,
                projectBuildSettings: projectBuildSettings,
                fileReferencePaths: fileReferencePaths,
                projectDirectory: projectDirectory,
                configuration: configuration,
                objects: objects
            )
        }
        .sorted { $0.name < $1.name }

        return XcodeProject(
            name: xcodeprojURL.deletingPathExtension().lastPathComponent,
            projectDirectory: projectDirectory.path,
            targets: appTargets
        )
    }

    private func parseAppTarget(
        _ targetObject: [String: Any],
        projectBuildSettings: [String: Any],
        fileReferencePaths: [String: String],
        projectDirectory: URL,
        configuration: String,
        objects: [String: Any]
    ) throws -> XcodeAppTarget {
        guard let name = targetObject["name"] as? String else {
            throw XcodeProjectParserError.missingTargetName
        }

        let targetSettings = buildSettings(
            forConfigurationList: targetObject["buildConfigurationList"] as? String,
            configuration: configuration,
            objects: objects
        )

        let settings = projectBuildSettings.merging(targetSettings) { _, targetValue in targetValue }
        let productName = resolvedSetting("PRODUCT_NAME", settings: settings, targetName: name)
            ?? targetObject["productName"] as? String
            ?? name
        let moduleName = makeModuleName(from: productName)
        let bundleIdentifier = resolvedSetting("PRODUCT_BUNDLE_IDENTIFIER", settings: settings, targetName: name)
            ?? "localdeploy.\(moduleName)"
        let displayName = resolvedSetting("INFOPLIST_KEY_CFBundleDisplayName", settings: settings, targetName: name)
            ?? productName
        let infoPlistPath = resolvedSetting("INFOPLIST_FILE", settings: settings, targetName: name)
        let deploymentTarget = resolvedSetting("XROS_DEPLOYMENT_TARGET", settings: settings, targetName: name)
            ?? "2.0"
        let supportedPlatforms = resolvedSetting("SUPPORTED_PLATFORMS", settings: settings, targetName: name)?
            .split(separator: " ")
            .map(String.init) ?? ["xros", "xrsimulator"]
        let targetedDeviceFamily = resolvedSetting("TARGETED_DEVICE_FAMILY", settings: settings, targetName: name)?
            .split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? [7]
        let marketingVersion = resolvedSetting("MARKETING_VERSION", settings: settings, targetName: name)
            ?? "1.0"
        let buildNumber = resolvedSetting("CURRENT_PROJECT_VERSION", settings: settings, targetName: name)
            ?? "1"
        let swiftVersion = resolvedSetting("SWIFT_VERSION", settings: settings, targetName: name)
            ?? "5.0"

        let swiftSourceFiles = swiftSources(
            for: targetObject,
            fileReferencePaths: fileReferencePaths,
            projectDirectory: projectDirectory,
            objects: objects
        )

        return XcodeAppTarget(
            name: name,
            productName: productName,
            moduleName: moduleName,
            bundleIdentifier: bundleIdentifier,
            displayName: displayName,
            infoPlistPath: infoPlistPath,
            deploymentTarget: deploymentTarget,
            supportedPlatforms: supportedPlatforms,
            targetedDeviceFamily: targetedDeviceFamily,
            marketingVersion: marketingVersion,
            buildNumber: buildNumber,
            swiftVersion: swiftVersion,
            swiftSourceFiles: swiftSourceFiles
        )
    }

    private func swiftSources(
        for targetObject: [String: Any],
        fileReferencePaths: [String: String],
        projectDirectory: URL,
        objects: [String: Any]
    ) -> [String] {
        let explicitSources = explicitSwiftSources(
            for: targetObject,
            fileReferencePaths: fileReferencePaths,
            objects: objects
        )
        let synchronizedSources = synchronizedSwiftSources(
            for: targetObject,
            projectDirectory: projectDirectory,
            objects: objects
        )

        return Array(Set(explicitSources + synchronizedSources)).sorted()
    }

    private func explicitSwiftSources(
        for targetObject: [String: Any],
        fileReferencePaths: [String: String],
        objects: [String: Any]
    ) -> [String] {
        let buildPhaseIDs = targetObject["buildPhases"] as? [String] ?? []

        return buildPhaseIDs.flatMap { phaseID -> [String] in
            guard
                let phase = objects[phaseID] as? [String: Any],
                phase["isa"] as? String == "PBXSourcesBuildPhase",
                let buildFileIDs = phase["files"] as? [String]
            else {
                return []
            }

            return buildFileIDs.compactMap { buildFileID in
                guard
                    let buildFile = objects[buildFileID] as? [String: Any],
                    let fileRefID = buildFile["fileRef"] as? String,
                    let path = fileReferencePaths[fileRefID],
                    path.hasSuffix(".swift")
                else {
                    return nil
                }

                return path
            }
        }
    }

    private func synchronizedSwiftSources(
        for targetObject: [String: Any],
        projectDirectory: URL,
        objects: [String: Any]
    ) -> [String] {
        let groupIDs = targetObject["fileSystemSynchronizedGroups"] as? [String] ?? []

        return groupIDs.flatMap { groupID -> [String] in
            guard
                let group = objects[groupID] as? [String: Any],
                group["isa"] as? String == "PBXFileSystemSynchronizedRootGroup",
                let path = group["path"] as? String
            else {
                return []
            }

            let rootURL = projectDirectory.appendingPathComponent(path, isDirectory: true)
            return scanSwiftSources(in: rootURL, relativeTo: projectDirectory)
        }
    }

    private func scanSwiftSources(in rootURL: URL, relativeTo projectDirectory: URL) -> [String] {
        guard
            let enumerator = FileManager.default.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        else {
            return []
        }

        var paths: [String] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension == "swift" else { continue }
            paths.append(relativePath(from: projectDirectory, to: fileURL))
        }

        return paths
    }

    private func buildSettings(
        forConfigurationList configurationListID: String?,
        configuration: String,
        objects: [String: Any]
    ) -> [String: Any] {
        guard
            let configurationListID,
            let configurationList = objects[configurationListID] as? [String: Any],
            let configurationIDs = configurationList["buildConfigurations"] as? [String]
        else {
            return [:]
        }

        let configurations = configurationIDs.compactMap { objects[$0] as? [String: Any] }
        let selected = configurations.first { $0["name"] as? String == configuration }
            ?? configurations.first

        return selected?["buildSettings"] as? [String: Any] ?? [:]
    }

    private func makeFileReferencePaths(rootObject: [String: Any], objects: [String: Any]) -> [String: String] {
        guard let mainGroupID = rootObject["mainGroup"] as? String else {
            return [:]
        }

        var paths: [String: String] = [:]
        walkGroup(id: mainGroupID, prefix: "", objects: objects, paths: &paths)
        return paths
    }

    private func walkGroup(
        id: String,
        prefix: String,
        objects: [String: Any],
        paths: inout [String: String]
    ) {
        guard let object = objects[id] as? [String: Any] else {
            return
        }

        let isa = object["isa"] as? String

        if isa == "PBXFileReference" {
            let path = object["path"] as? String ?? object["name"] as? String
            if let path {
                paths[id] = joinedPath(prefix, path)
            }
            return
        }

        guard isa == "PBXGroup" || isa == "PBXFileSystemSynchronizedRootGroup" else {
            return
        }

        let groupPath = object["path"] as? String
        let nextPrefix = groupPath.map { joinedPath(prefix, $0) } ?? prefix
        let children = object["children"] as? [String] ?? []

        for child in children {
            walkGroup(id: child, prefix: nextPrefix, objects: objects, paths: &paths)
        }
    }

    private func joinedPath(_ lhs: String, _ rhs: String) -> String {
        lhs.isEmpty ? rhs : "\(lhs)/\(rhs)"
    }

    private func relativePath(from baseURL: URL, to fileURL: URL) -> String {
        let basePath = baseURL.standardizedFileURL.path
        let filePath = fileURL.standardizedFileURL.path
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"

        if filePath.hasPrefix(prefix) {
            return String(filePath.dropFirst(prefix.count))
        }

        return fileURL.lastPathComponent
    }

    private func resolvedSetting(_ key: String, settings: [String: Any], targetName: String) -> String? {
        guard let value = settings[key] else {
            return nil
        }

        if let string = value as? String {
            return resolveVariables(string, targetName: targetName)
        }

        if let array = value as? [String] {
            return array.map { resolveVariables($0, targetName: targetName) }.joined(separator: " ")
        }

        return "\(value)"
    }

    private func resolveVariables(_ value: String, targetName: String) -> String {
        value
            .replacingOccurrences(of: "$(TARGET_NAME)", with: targetName)
            .replacingOccurrences(of: "${TARGET_NAME}", with: targetName)
    }

    private func makeModuleName(from productName: String) -> String {
        let scalars = productName.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : "_"
        }
        let moduleName = String(scalars)
        return moduleName.isEmpty ? "LocalDeployApp" : moduleName
    }
}

public enum XcodeProjectParserError: Error, Equatable, LocalizedError, Sendable {
    case invalidProjectFile
    case missingTargetName

    public var errorDescription: String? {
        switch self {
        case .invalidProjectFile:
            "The Xcode project file could not be parsed."
        case .missingTargetName:
            "An app target is missing a name."
        }
    }
}
