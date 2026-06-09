import Darwin
import Foundation

struct CompilerRuntimeStore {
    private let fileManager = FileManager.default
    private let inspector = MachOPlatformInspector()

    func importArchive(from url: URL) throws -> CompilerRuntimeSummary {
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let runtimeDirectory = try makeRuntimeDirectory(originalURL: url)
        _ = try ZipArchiveReader().extract(data: data, to: runtimeDirectory.extractedURL)
        return try inspectRuntime(
            rootURL: runtimeDirectory.extractedURL,
            originalFilename: url.lastPathComponent
        )
    }

    func currentRuntime() -> CompilerRuntimeSummary? {
        for candidate in runtimeRoots() {
            if let summary = try? inspectRuntime(rootURL: candidate, originalFilename: nil) {
                return summary
            }
        }
        return nil
    }

    private func makeRuntimeDirectory(originalURL: URL) throws -> (extractedURL: URL, timestamp: String) {
        let timestamp = ISO8601DateFormatter()
            .string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let baseName = originalURL.deletingPathExtension().lastPathComponent
        let extractedURL = try toolchainsDirectory()
            .appendingPathComponent("\(baseName)-\(timestamp)", isDirectory: true)
        try? fileManager.removeItem(at: extractedURL)
        try fileManager.createDirectory(at: extractedURL, withIntermediateDirectories: true)
        return (extractedURL, timestamp)
    }

    private func inspectRuntime(rootURL: URL, originalFilename: String?) throws -> CompilerRuntimeSummary {
        guard let executableURL = findRuntimeExecutable(in: rootURL) else {
            throw CompilerRuntimeError.missingRuntimeExecutable
        }

        let platform = try inspector.inspectExecutable(at: executableURL)
        return CompilerRuntimeSummary(
            originalFilename: originalFilename,
            rootURL: rootURL,
            executableURL: executableURL,
            platform: platform
        )
    }

    private func runtimeRoots() -> [URL] {
        var roots: [URL] = []

        if let privateFrameworksURL = Bundle.main.privateFrameworksURL {
            roots.append(privateFrameworksURL)
        }

        if let bundleRuntime = Bundle.main.url(forResource: "CompilerCore", withExtension: "framework") {
            roots.append(bundleRuntime.deletingLastPathComponent())
        }

        if let toolchains = try? toolchainsDirectory(),
           let contents = try? fileManager.contentsOfDirectory(
               at: toolchains,
               includingPropertiesForKeys: [.contentModificationDateKey],
               options: [.skipsHiddenFiles]
           ) {
            roots.append(contentsOf:
                contents.sorted { lhs, rhs in
                    let lhsDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))
                        .flatMap(\.contentModificationDate) ?? .distantPast
                    let rhsDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))
                        .flatMap(\.contentModificationDate) ?? .distantPast
                    return lhsDate > rhsDate
                }
            )
        }

        return roots
    }

    private func toolchainsDirectory() throws -> URL {
        let supportDirectory = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let toolchainsDirectory = supportDirectory.appendingPathComponent("Toolchains", isDirectory: true)
        try fileManager.createDirectory(at: toolchainsDirectory, withIntermediateDirectories: true)
        return toolchainsDirectory
    }

    private func findRuntimeExecutable(in rootURL: URL) -> URL? {
        let directCandidates = [
            rootURL.appendingPathComponent("CompilerCore.framework/CompilerCore"),
            rootURL.appendingPathComponent("libCompilerCore.dylib"),
            rootURL.appendingPathComponent("CompilerCore.dylib")
        ]

        for candidate in directCandidates where fileManager.fileExists(atPath: candidate.path) {
            return candidate
        }

        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        for case let url as URL in enumerator {
            if url.lastPathComponent == "CompilerCore",
               url.deletingLastPathComponent().pathExtension == "framework" {
                return url
            }

            if url.lastPathComponent == "libCompilerCore.dylib"
                || url.lastPathComponent == "CompilerCore.dylib" {
                return url
            }
        }

        return nil
    }
}

struct CompilerRuntimeInvoker {
    func compile(
        runtime: CompilerRuntimeSummary,
        planURL: URL,
        workspaceURL: URL,
        appBundleURL: URL,
        diagnosticsURL: URL
    ) -> CompilerRuntimeInvocationResult {
        guard runtime.platform.canLoadInCurrentProcess else {
            return .blocked(
                "Compiler runtime is \(runtime.platform.platformName), not loadable in this process."
            )
        }

        let handle = dlopen(runtime.executableURL.path, RTLD_NOW | RTLD_LOCAL)
        guard let handle else {
            let message = dlerror().map { String(cString: $0) } ?? "dlopen failed."
            return .failed(message)
        }
        defer {
            dlclose(handle)
        }

        guard let symbol = dlsym(handle, "localdeploy_compile_visionos_app") else {
            return .blocked(
                "Runtime loaded, but localdeploy_compile_visionos_app was not exported."
            )
        }

        typealias BuildFunction = @convention(c) (
            UnsafePointer<CChar>,
            UnsafePointer<CChar>,
            UnsafePointer<CChar>,
            UnsafePointer<CChar>
        ) -> Int32

        let build = unsafeBitCast(symbol, to: BuildFunction.self)
        let exitCode = planURL.path.withCString { planPath in
            workspaceURL.path.withCString { workspacePath in
                appBundleURL.path.withCString { appPath in
                    diagnosticsURL.path.withCString { diagnosticsPath in
                        build(planPath, workspacePath, appPath, diagnosticsPath)
                    }
                }
            }
        }

        if exitCode == 0 {
            return .succeeded("Runtime returned success.")
        }

        let diagnostics = (try? String(contentsOf: diagnosticsURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if exitCode == 78 {
            return .blocked(diagnostics?.isEmpty == false ? diagnostics! : "Runtime blocked.")
        }

        return .failed(diagnostics?.isEmpty == false ? diagnostics! : "Runtime returned \(exitCode).")
    }
}

struct CompilerRuntimeSummary: Equatable {
    var originalFilename: String?
    var rootURL: URL
    var executableURL: URL
    var platform: MachOPlatformSummary
}

enum CompilerRuntimeInvocationResult: Equatable {
    case succeeded(String)
    case blocked(String)
    case failed(String)
}

enum CompilerRuntimeImportState: Equatable {
    case idle
    case loading
    case ready
    case failed(String)
}

enum CompilerRuntimeError: LocalizedError {
    case missingRuntimeExecutable

    var errorDescription: String? {
        switch self {
        case .missingRuntimeExecutable:
            "The runtime ZIP must contain CompilerCore.framework/CompilerCore or libCompilerCore.dylib."
        }
    }
}
