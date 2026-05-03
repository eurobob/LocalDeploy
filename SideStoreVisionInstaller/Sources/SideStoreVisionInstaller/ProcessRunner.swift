//
//  ProcessRunner.swift
//  SideStoreVisionInstaller
//
//  Thin Foundation Process wrapper. Runs a command, optionally streaming
//  stdout/stderr line-by-line to a callback, and returns exit status +
//  captured output. Single source of truth for invoking external tooling
//  (idevicepair, pymobiledevice3, etc.).
//

import Foundation

struct ProcessResult {
    var exitCode: Int32
    var stdout: String
    var stderr: String
}

enum ProcessError: Error, CustomStringConvertible {
    case launchFailed(String)
    case nonZeroExit(command: String, code: Int32, stderr: String)
    case toolNotFound(String)

    var description: String {
        switch self {
        case .launchFailed(let m): return "launch failed: \(m)"
        case .nonZeroExit(let cmd, let code, let stderr):
            return "\(cmd) exited \(code): \(stderr.isEmpty ? "(no stderr)" : stderr)"
        case .toolNotFound(let tool):
            return "\(tool) not found on PATH"
        }
    }
}

enum ProcessRunner {
    /// Resolve a tool name to an absolute path via `which`. Returns nil if not found.
    static func locate(_ tool: String) -> URL? {
        let process = Process()
        process.launchPath = "/usr/bin/env"
        process.arguments = ["which", tool]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    /// Run a command to completion, capturing all stdout/stderr.
    static func run(
        _ executable: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil
    ) throws -> ProcessResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            throw ProcessError.launchFailed("\(executable.path): \(error.localizedDescription)")
        }
        process.waitUntilExit()

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()

        return ProcessResult(
            exitCode: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    /// Run a command, streaming stdout lines to a handler as they arrive.
    /// Useful for long-running commands like `pymobiledevice3 apps install`.
    static func stream(
        _ executable: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        onStdout: @escaping (String) -> Void,
        onStderr: @escaping (String) -> Void
    ) throws -> Int32 {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                onStdout(String(line))
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                onStderr(String(line))
            }
        }

        do {
            try process.run()
        } catch {
            throw ProcessError.launchFailed("\(executable.path): \(error.localizedDescription)")
        }
        process.waitUntilExit()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil

        return process.terminationStatus
    }
}
