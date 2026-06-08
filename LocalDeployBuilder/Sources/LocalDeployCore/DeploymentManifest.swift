import Foundation

public struct DeploymentManifest: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var app: AppDescriptor
    public var source: SourceDescriptor
    public var deployment: DeploymentDescriptor
    public var metadata: [String: String]

    public init(
        schemaVersion: Int = 1,
        app: AppDescriptor,
        source: SourceDescriptor,
        deployment: DeploymentDescriptor,
        metadata: [String: String] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.app = app
        self.source = source
        self.deployment = deployment
        self.metadata = metadata
    }
}

public struct AppDescriptor: Codable, Equatable, Sendable {
    public var displayName: String
    public var bundleIdentifier: String
    public var platform: ApplePlatform

    public init(
        displayName: String,
        bundleIdentifier: String,
        platform: ApplePlatform = .visionOS
    ) {
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.platform = platform
    }
}

public enum ApplePlatform: String, Codable, Equatable, Sendable {
    case visionOS
    case iOS
    case iPadOS
}

public struct SourceDescriptor: Codable, Equatable, Sendable {
    public var origin: URL
    public var branch: String
    public var commit: String?
    public var manifestPath: String

    public init(
        origin: URL,
        branch: String,
        commit: String? = nil,
        manifestPath: String = "localdeploy.json"
    ) {
        self.origin = origin
        self.branch = branch
        self.commit = commit
        self.manifestPath = manifestPath
    }
}

public struct DeploymentDescriptor: Codable, Equatable, Sendable {
    public var mode: DeploymentMode
    public var artifact: ArtifactDescriptor?
    public var remoteBuild: RemoteBuildDescriptor?
    public var localBuild: LocalBuildDescriptor?

    public init(
        mode: DeploymentMode,
        artifact: ArtifactDescriptor? = nil,
        remoteBuild: RemoteBuildDescriptor? = nil,
        localBuild: LocalBuildDescriptor? = nil
    ) {
        self.mode = mode
        self.artifact = artifact
        self.remoteBuild = remoteBuild
        self.localBuild = localBuild
    }
}

public enum DeploymentMode: String, Codable, Equatable, Sendable {
    case signedIPA
    case remoteBuild
    case localBuild
}

public struct ArtifactDescriptor: Codable, Equatable, Sendable {
    public var ipaURL: URL
    public var sha256: String?
    public var sizeBytes: Int?

    public init(ipaURL: URL, sha256: String? = nil, sizeBytes: Int? = nil) {
        self.ipaURL = ipaURL
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
    }
}

public struct RemoteBuildDescriptor: Codable, Equatable, Sendable {
    public var endpoint: URL
    public var scheme: String
    public var configuration: String
    public var xcodeVersion: String?

    public init(
        endpoint: URL,
        scheme: String,
        configuration: String = "Debug",
        xcodeVersion: String? = nil
    ) {
        self.endpoint = endpoint
        self.scheme = scheme
        self.configuration = configuration
        self.xcodeVersion = xcodeVersion
    }
}

public struct LocalBuildDescriptor: Codable, Equatable, Sendable {
    public var recipe: String
    public var toolchain: String

    public init(recipe: String, toolchain: String = "visionos-swift") {
        self.recipe = recipe
        self.toolchain = toolchain
    }
}
