import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct BranchManifestRequest: Equatable, Sendable {
    public var origin: URL
    public var branch: String
    public var manifestPath: String
    public var rawContentBaseURL: URL?

    public init(
        origin: URL,
        branch: String,
        manifestPath: String = "localdeploy.json",
        rawContentBaseURL: URL? = nil
    ) {
        self.origin = origin
        self.branch = branch
        self.manifestPath = manifestPath
        self.rawContentBaseURL = rawContentBaseURL
    }
}

public struct ManifestFetchResult: Equatable, Sendable {
    public var manifest: DeploymentManifest
    public var manifestURL: URL

    public init(manifest: DeploymentManifest, manifestURL: URL) {
        self.manifest = manifest
        self.manifestURL = manifestURL
    }
}

public protocol ManifestSourceProvider: Sendable {
    func fetchManifest(for request: BranchManifestRequest) async throws -> ManifestFetchResult
}

public struct HTTPSManifestSourceProvider: ManifestSourceProvider {
    private let session: URLSession
    private let decoder: JSONDecoder

    public init(session: URLSession = .shared, decoder: JSONDecoder = JSONDecoder()) {
        self.session = session
        self.decoder = decoder
    }

    public func fetchManifest(for request: BranchManifestRequest) async throws -> ManifestFetchResult {
        let manifestURL = try ManifestURLResolver().manifestURL(for: request)
        let (data, response) = try await session.data(from: manifestURL)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw ManifestFetchError.invalidResponse
        }

        guard (200..<300).contains(httpResponse.statusCode) else {
            throw ManifestFetchError.httpStatus(httpResponse.statusCode)
        }

        let manifest = try decoder.decode(DeploymentManifest.self, from: data)
        return ManifestFetchResult(manifest: manifest, manifestURL: manifestURL)
    }
}

public struct ManifestURLResolver: Sendable {
    public init() {}

    public func manifestURL(for request: BranchManifestRequest) throws -> URL {
        if let rawContentBaseURL = request.rawContentBaseURL {
            return rawContentBaseURL
                .appendingPathComponent(request.branch)
                .appendingPathComponent(request.manifestPath)
        }

        if let githubURL = githubRawURL(for: request) {
            return githubURL
        }

        throw ManifestFetchError.unsupportedOrigin(request.origin)
    }

    private func githubRawURL(for request: BranchManifestRequest) -> URL? {
        guard request.origin.host?.lowercased() == "github.com" else {
            return nil
        }

        let pathComponents = request.origin.path
            .split(separator: "/")
            .map(String.init)

        guard pathComponents.count >= 2 else {
            return nil
        }

        let owner = pathComponents[0]
        let repo = pathComponents[1].replacingOccurrences(of: ".git", with: "")

        return URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(request.branch)/\(request.manifestPath)")
    }
}

public enum ManifestFetchError: Error, Equatable, LocalizedError, Sendable {
    case unsupportedOrigin(URL)
    case invalidResponse
    case httpStatus(Int)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedOrigin(origin):
            "No visionOS-safe manifest URL strategy is configured for \(origin.absoluteString)."
        case .invalidResponse:
            "The manifest request did not return an HTTP response."
        case let .httpStatus(statusCode):
            "The manifest request failed with HTTP \(statusCode)."
        }
    }
}
