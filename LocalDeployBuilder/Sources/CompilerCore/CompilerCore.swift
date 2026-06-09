import Foundation
import Darwin

private let compilerCoreBlockedExitCode: Int32 = 78
private let compilerHelperProbeName = "CompilerHelperProbe"

@_cdecl("localdeploy_compile_visionos_app")
public func localdeploy_compile_visionos_app(
    _ planPathPointer: UnsafePointer<CChar>,
    _ workspacePathPointer: UnsafePointer<CChar>,
    _ appBundlePathPointer: UnsafePointer<CChar>,
    _ diagnosticsPathPointer: UnsafePointer<CChar>
) -> Int32 {
    let planPath = String(cString: planPathPointer)
    let workspacePath = String(cString: workspacePathPointer)
    let appBundlePath = String(cString: appBundlePathPointer)
    let diagnosticsPath = String(cString: diagnosticsPathPointer)

    do {
        let plan = try CompilerCoreBuildPlan.load(from: URL(fileURLWithPath: planPath))
        let diagnostics = """
        CompilerCore loaded inside LocalDeploy.
        Target: \(plan.targetName)
        Product: \(plan.productName)
        Bundle: \(plan.bundleIdentifier)
        Sources: \(plan.swiftSourcePaths.count)
        Workspace: \(workspacePath)
        App bundle: \(appBundlePath)

        \(CompilerHelperProbe().run(diagnosticsDirectory: URL(fileURLWithPath: diagnosticsPath).deletingLastPathComponent()))

        The signed backend boundary is working. The Swift compiler driver/linker is not embedded yet, so CompilerCore cannot emit \(plan.executableName).
        """
        try diagnostics.write(
            to: URL(fileURLWithPath: diagnosticsPath),
            atomically: true,
            encoding: .utf8
        )
        return compilerCoreBlockedExitCode
    } catch {
        let diagnostics = "CompilerCore could not read build plan at \(planPath): \(error.localizedDescription)"
        try? diagnostics.write(
            to: URL(fileURLWithPath: diagnosticsPath),
            atomically: true,
            encoding: .utf8
        )
        return 1
    }
}

private struct CompilerHelperProbe {
    func run(diagnosticsDirectory: URL) -> String {
        guard let helperURL = helperExecutableURL() else {
            return """
            Helper probe: \(compilerHelperProbeName) was not found in the app bundle.
            \(bundleSearchDiagnostic())
            """
        }

        let stdoutURL = diagnosticsDirectory.appendingPathComponent("compiler-helper-probe.stdout.txt")
        let stderrURL = diagnosticsDirectory.appendingPathComponent("compiler-helper-probe.stderr.txt")

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer {
            posix_spawn_file_actions_destroy(&fileActions)
        }

        posix_spawn_file_actions_addopen(
            &fileActions,
            STDOUT_FILENO,
            stdoutURL.path,
            O_WRONLY | O_CREAT | O_TRUNC,
            0o644
        )
        posix_spawn_file_actions_addopen(
            &fileActions,
            STDERR_FILENO,
            stderrURL.path,
            O_WRONLY | O_CREAT | O_TRUNC,
            0o644
        )

        var pid = pid_t()
        let arguments = [helperURL.path, "from-CompilerCore"]
        let spawnResult = withCStringArray(arguments) { argv in
            posix_spawn(&pid, helperURL.path, &fileActions, nil, argv, nil)
        }

        guard spawnResult == 0 else {
            return "Helper probe: posix_spawn failed with errno \(spawnResult) (\(String(cString: strerror(spawnResult))))."
        }

        var status: Int32 = 0
        let waitResult = waitpid(pid, &status, 0)
        guard waitResult == pid else {
            return "Helper probe: waitpid failed with errno \(errno) (\(String(cString: strerror(errno))))."
        }

        let stdout = readText(from: stdoutURL)
        let stderr = readText(from: stderrURL)
        return """
        Helper probe: launched \(helperURL.path) with status \(decodedExitStatus(status)).
        Helper stdout:
        \(stdout.isEmpty ? "<empty>" : stdout)
        Helper stderr:
        \(stderr.isEmpty ? "<empty>" : stderr)
        """
    }

    private func helperExecutableURL() -> URL? {
        if let directHit = helperCandidateURLs().first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            return directHit
        }

        return recursiveURLs(named: compilerHelperProbeName).first
    }

    private func helperCandidateURLs() -> [URL] {
        let bundle = Bundle.main
        return [
            bundle.url(forAuxiliaryExecutable: compilerHelperProbeName),
            bundle.executableURL?.deletingLastPathComponent().appendingPathComponent(compilerHelperProbeName),
            bundle.bundleURL.appendingPathComponent(compilerHelperProbeName),
            bundle.bundleURL.appendingPathComponent("Executables/\(compilerHelperProbeName)"),
            bundle.bundleURL.appendingPathComponent("Helpers/\(compilerHelperProbeName)"),
            bundle.bundleURL.appendingPathComponent("Frameworks/\(compilerHelperProbeName)")
        ].compactMap { $0 }
    }

    private func bundleSearchDiagnostic() -> String {
        var lines = [
            "Bundle URL: \(Bundle.main.bundleURL.path)",
            "Main executable: \(Bundle.main.executableURL?.path ?? "<nil>")",
            "Search candidates:"
        ]

        for url in helperCandidateURLs() {
            lines.append(
                "- \(relativePath(url)): exists=\(FileManager.default.fileExists(atPath: url.path)) executable=\(FileManager.default.isExecutableFile(atPath: url.path))"
            )
        }

        let matches = recursiveURLs(named: compilerHelperProbeName)
        lines.append("Recursive matches: \(matches.isEmpty ? "<none>" : "")")
        for url in matches {
            lines.append("- \(relativePath(url)): executable=\(FileManager.default.isExecutableFile(atPath: url.path))")
        }

        let entries = bundleEntries(limit: 120)
        lines.append("Bundle entries (first \(entries.count)):")
        for url in entries {
            lines.append("- \(relativePath(url))")
        }

        return lines.joined(separator: "\n")
    }

    private func recursiveURLs(named name: String) -> [URL] {
        bundleEntries(limit: .max).filter { $0.lastPathComponent == name }
    }

    private func bundleEntries(limit: Int) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: Bundle.main.bundleURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var urls: [URL] = []
        for case let url as URL in enumerator {
            urls.append(url)
            if urls.count >= limit {
                break
            }
        }
        return urls
    }

    private func relativePath(_ url: URL) -> String {
        let root = Bundle.main.bundleURL.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(root + "/") {
            return String(path.dropFirst(root.count + 1))
        }
        return path
    }

    private func readText(from url: URL) -> String {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func decodedExitStatus(_ status: Int32) -> String {
        if status & 0x7f == 0 {
            return "exit \((status >> 8) & 0xff)"
        }
        return "raw \(status)"
    }

    private func withCStringArray<R>(
        _ strings: [String],
        _ body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> R
    ) -> R {
        let cStrings = strings.map { strdup($0)! }
        defer {
            for pointer in cStrings {
                free(pointer)
            }
        }

        var argv: [UnsafeMutablePointer<CChar>?] = cStrings.map { Optional($0) }
        argv.append(nil)
        return argv.withUnsafeMutableBufferPointer { buffer in
            body(buffer.baseAddress!)
        }
    }
}

private struct CompilerCoreBuildPlan: Decodable {
    var targetName: String
    var productName: String
    var executableName: String
    var bundleIdentifier: String
    var swiftSourcePaths: [String]

    static func load(from url: URL) throws -> CompilerCoreBuildPlan {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(CompilerCoreBuildPlan.self, from: data)
    }
}
