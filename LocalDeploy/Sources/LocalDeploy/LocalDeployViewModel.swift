import Foundation
import LocalDeployCore

@MainActor
final class LocalDeployViewModel: ObservableObject {
    @Published private(set) var archiveState: ArchiveImportState = .idle
    @Published private(set) var importedArchive: ImportedArchiveSummary?
    @Published private(set) var onDeviceBuildState: OnDeviceBuildState = .idle
    @Published private(set) var onDeviceBuildResult: OnDeviceBuildResult?
    @Published private(set) var compilerRuntimeState: CompilerRuntimeImportState = .idle
    @Published private(set) var compilerRuntimeSummary: CompilerRuntimeSummary?

    private let fileManager: FileManager
    private let buildEngine: OnDeviceBuildEngine
    private let compilerRuntimeStore: CompilerRuntimeStore

    init(
        fileManager: FileManager = .default,
        buildEngine: OnDeviceBuildEngine? = nil,
        compilerRuntimeStore: CompilerRuntimeStore? = nil
    ) {
        self.fileManager = fileManager
        self.buildEngine = buildEngine ?? OnDeviceBuildEngine()
        self.compilerRuntimeStore = compilerRuntimeStore ?? CompilerRuntimeStore()
        refreshCompilerRuntime()
    }

    func importRepositoryArchive(from url: URL) async {
        archiveState = .loading
        importedArchive = nil
        onDeviceBuildState = .idle
        onDeviceBuildResult = nil

        let hasSecurityScope = url.startAccessingSecurityScopedResource()
        defer {
            if hasSecurityScope {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            let importDirectory = try makeImportDirectory(originalURL: url)
            let entries = try ZipArchiveReader().extract(data: data, to: importDirectory.extractedURL)
            let storedURL = try storeArchive(data: data, originalURL: url)
            let projects = try inspectProjects(in: importDirectory.extractedURL)
            let summary = ImportedArchiveSummary(
                originalFilename: url.lastPathComponent,
                storedURL: storedURL,
                extractedURL: importDirectory.extractedURL,
                sizeBytes: data.count,
                entryCount: entries.count,
                sampleEntries: Array(entries.map(\.path).prefix(20)),
                projects: projects
            )

            importedArchive = summary
            archiveState = .ready
            buildImportedArchiveOnDevice()
        } catch {
            archiveState = .failed(error.localizedDescription)
        }
    }

    func buildImportedArchiveOnDevice() {
        guard let importedArchive else {
            onDeviceBuildState = .failed(OnDeviceBuildError.noImportedArchive.localizedDescription)
            return
        }

        onDeviceBuildState = .building
        onDeviceBuildResult = nil

        do {
            onDeviceBuildResult = try buildEngine.build(from: importedArchive)
            onDeviceBuildState = .ready
        } catch {
            onDeviceBuildState = .failed(error.localizedDescription)
        }
    }

    func importCompilerRuntimeArchive(from url: URL) async {
        compilerRuntimeState = .loading
        compilerRuntimeSummary = nil

        let hasSecurityScope = url.startAccessingSecurityScopedResource()
        defer {
            if hasSecurityScope {
                url.stopAccessingSecurityScopedResource()
            }
        }

        do {
            compilerRuntimeSummary = try compilerRuntimeStore.importArchive(from: url)
            compilerRuntimeState = .ready

            if importedArchive != nil {
                buildImportedArchiveOnDevice()
            }
        } catch {
            compilerRuntimeState = .failed(error.localizedDescription)
        }
    }

    func refreshCompilerRuntime() {
        if let summary = compilerRuntimeStore.currentRuntime() {
            compilerRuntimeSummary = summary
            compilerRuntimeState = .ready
        } else {
            compilerRuntimeSummary = nil
            compilerRuntimeState = .idle
        }
    }

    func setArchiveImportFailure(_ message: String) {
        archiveState = .failed(message)
    }

    func setCompilerRuntimeImportFailure(_ message: String) {
        compilerRuntimeState = .failed(message)
    }

    private func storeArchive(data: Data, originalURL: URL) throws -> URL {
        let importsDirectory = try importsDirectory()
        let timestamp = ISO8601DateFormatter()
            .string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let baseName = originalURL.deletingPathExtension().lastPathComponent
        let filename = "\(baseName)-\(timestamp).zip"
        let destination = importsDirectory.appendingPathComponent(filename)
        try data.write(to: destination, options: [.atomic])
        return destination
    }

    private func makeImportDirectory(originalURL: URL) throws -> (extractedURL: URL, timestamp: String) {
        let importsDirectory = try importsDirectory()
        let timestamp = ISO8601DateFormatter()
            .string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let baseName = originalURL.deletingPathExtension().lastPathComponent
        let extractedURL = importsDirectory.appendingPathComponent("\(baseName)-\(timestamp)", isDirectory: true)
        try? fileManager.removeItem(at: extractedURL)
        try fileManager.createDirectory(at: extractedURL, withIntermediateDirectories: true)
        return (extractedURL, timestamp)
    }

    private func importsDirectory() throws -> URL {
        let supportDirectory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let importsDirectory = supportDirectory.appendingPathComponent("ImportedArchives", isDirectory: true)
        try fileManager.createDirectory(at: importsDirectory, withIntermediateDirectories: true)
        return importsDirectory
    }

    private func inspectProjects(in rootURL: URL) throws -> [ImportedProjectSummary] {
        let projectURLs = findXcodeProjects(in: rootURL)
        return try projectURLs.map { projectURL in
            let project = try XcodeProjectParser().parseProject(at: projectURL)
            return ImportedProjectSummary(
                name: project.name,
                relativePath: relativePath(from: rootURL, to: projectURL),
                targets: project.targets.map { target in
                    ImportedTargetSummary(
                        name: target.name,
                        bundleIdentifier: target.bundleIdentifier,
                        deploymentTarget: target.deploymentTarget,
                        swiftSourceCount: target.swiftSourceFiles.isEmpty
                            ? countSwiftFiles(near: projectURL)
                            : target.swiftSourceFiles.count
                    )
                }
            )
        }
        .sorted { $0.relativePath < $1.relativePath }
    }

    private func findXcodeProjects(in rootURL: URL) -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var projects: [URL] = []
        for case let url as URL in enumerator {
            if url.pathExtension == "xcodeproj" {
                projects.append(url)
                enumerator.skipDescendants()
            }
        }
        return projects
    }

    private func countSwiftFiles(near projectURL: URL) -> Int {
        let rootURL = projectURL.deletingLastPathComponent()
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        return enumerator.reduce(0) { count, element in
            guard let url = element as? URL else {
                return count
            }
            return url.pathExtension == "swift" ? count + 1 : count
        }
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

struct ImportedArchiveSummary: Equatable {
    var originalFilename: String
    var storedURL: URL
    var extractedURL: URL
    var sizeBytes: Int
    var entryCount: Int
    var sampleEntries: [String]
    var projects: [ImportedProjectSummary]
}

struct ImportedProjectSummary: Equatable {
    var name: String
    var relativePath: String
    var targets: [ImportedTargetSummary]
}

struct ImportedTargetSummary: Equatable {
    var name: String
    var bundleIdentifier: String
    var deploymentTarget: String
    var swiftSourceCount: Int
}

enum ArchiveImportState: Equatable {
    case idle
    case loading
    case ready
    case failed(String)
}
