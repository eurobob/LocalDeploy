import Foundation

public struct DeploymentPlanner: Sendable {
    public init() {}

    public func makePlan(from manifest: DeploymentManifest) throws -> DeploymentPlan {
        try validate(manifest)

        switch manifest.deployment.mode {
        case .signedIPA:
            guard let artifact = manifest.deployment.artifact else {
                throw DeploymentValidationError.missingSignedArtifact
            }

            return DeploymentPlan(
                app: manifest.app,
                source: manifest.source,
                action: .installSignedIPA(artifact)
            )

        case .remoteBuild:
            guard let remoteBuild = manifest.deployment.remoteBuild else {
                throw DeploymentValidationError.missingRemoteBuild
            }

            return DeploymentPlan(
                app: manifest.app,
                source: manifest.source,
                action: .requestRemoteBuild(remoteBuild)
            )

        case .localBuild:
            guard let localBuild = manifest.deployment.localBuild else {
                throw DeploymentValidationError.missingLocalBuild
            }

            return DeploymentPlan(
                app: manifest.app,
                source: manifest.source,
                action: .attemptLocalBuild(localBuild)
            )
        }
    }

    public func validate(_ manifest: DeploymentManifest) throws {
        guard manifest.schemaVersion == 1 else {
            throw DeploymentValidationError.unsupportedSchemaVersion(manifest.schemaVersion)
        }

        guard manifest.app.platform == .visionOS else {
            throw DeploymentValidationError.unsupportedPlatform(manifest.app.platform)
        }

        guard manifest.app.bundleIdentifier.contains(".") else {
            throw DeploymentValidationError.invalidBundleIdentifier
        }

        guard !manifest.source.branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DeploymentValidationError.emptyBranch
        }
    }
}

public struct DeploymentPlan: Codable, Equatable, Sendable {
    public var app: AppDescriptor
    public var source: SourceDescriptor
    public var action: DeploymentAction

    public init(app: AppDescriptor, source: SourceDescriptor, action: DeploymentAction) {
        self.app = app
        self.source = source
        self.action = action
    }
}

public enum DeploymentAction: Codable, Equatable, Sendable {
    case installSignedIPA(ArtifactDescriptor)
    case requestRemoteBuild(RemoteBuildDescriptor)
    case attemptLocalBuild(LocalBuildDescriptor)
}

public enum DeploymentValidationError: Error, Equatable, LocalizedError, Sendable {
    case unsupportedSchemaVersion(Int)
    case unsupportedPlatform(ApplePlatform)
    case invalidBundleIdentifier
    case emptyBranch
    case missingSignedArtifact
    case missingRemoteBuild
    case missingLocalBuild

    public var errorDescription: String? {
        switch self {
        case let .unsupportedSchemaVersion(version):
            "Unsupported manifest schema version \(version)."
        case let .unsupportedPlatform(platform):
            "LocalDeploy currently targets visionOS, not \(platform.rawValue)."
        case .invalidBundleIdentifier:
            "The bundle identifier is not valid."
        case .emptyBranch:
            "The source branch is empty."
        case .missingSignedArtifact:
            "signedIPA deployments require an artifact."
        case .missingRemoteBuild:
            "remoteBuild deployments require a remoteBuild block."
        case .missingLocalBuild:
            "localBuild deployments require a localBuild block."
        }
    }
}
