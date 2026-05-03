//
//  DevicePairing.swift
//  SideStoreVisionInstaller
//
//  Wraps `idevicepair` for both pair-state queries and the wireless-pair
//  flow. The wireless flow has a stdin-blocking PIN prompt; this module
//  drives the child process via a pseudo-terminal so we can forward the
//  PIN from our caller (and capture device output during pairing).
//

import Darwin
import Foundation

enum PairingState: Equatable {
    case notPaired
    case pairedOverUSB
    case pairedOverNetwork
    case unknown(String)
}

enum DevicePairingError: Error, CustomStringConvertible {
    case idevicepairMissing
    case validateFailed(String)
    case pairFailed(String)

    var description: String {
        switch self {
        case .idevicepairMissing:
            return "idevicepair not found on PATH. Install libimobiledevice."
        case .validateFailed(let m): return "validate failed: \(m)"
        case .pairFailed(let m): return "pair failed: \(m)"
        }
    }
}

enum DevicePairing {

    /// Cheap pair-state probe over USB then Wi-Fi.
    static func state(udid: String) throws -> PairingState {
        guard let bin = ProcessRunner.locate("idevicepair") else {
            throw DevicePairingError.idevicepairMissing
        }

        let usb = try ProcessRunner.run(bin, arguments: ["-u", udid, "validate"])
        if usb.exitCode == 0 { return .pairedOverUSB }

        let net = try ProcessRunner.run(bin, arguments: ["-n", "-u", udid, "validate"])
        if net.exitCode == 0 { return .pairedOverNetwork }

        // Treat anything else as not-paired; the actual error text helps debugging.
        let stderr = (usb.stderr + "\n" + net.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
        return stderr.isEmpty ? .notPaired : .unknown(stderr)
    }

    /// Drive `idevicepair -w pair` interactively. The handler is called once
    /// the child asks for the PIN; whatever string the handler returns is
    /// fed back as the PIN. Returns when the child exits.
    static func wirelessPair(udid: String, pinProvider: () async -> String) async throws {
        guard let bin = ProcessRunner.locate("idevicepair") else {
            throw DevicePairingError.idevicepairMissing
        }

        // Run via a pseudo-terminal so the child believes it is interactive
        // and prompts for the PIN as it normally would.
        var master: Int32 = 0
        var replica: Int32 = 0
        guard openpty(&master, &replica, nil, nil, nil) == 0 else {
            throw DevicePairingError.pairFailed("openpty: \(String(cString: strerror(errno)))")
        }

        let process = Process()
        process.executableURL = bin
        process.arguments = ["-w", "-u", udid, "pair"]

        let replicaHandle = FileHandle(fileDescriptor: replica, closeOnDealloc: true)
        let masterHandle = FileHandle(fileDescriptor: master, closeOnDealloc: true)
        process.standardInput = replicaHandle
        process.standardOutput = replicaHandle
        process.standardError = replicaHandle

        do {
            try process.run()
        } catch {
            throw DevicePairingError.pairFailed("launch: \(error.localizedDescription)")
        }

        var capturedOutput = ""
        var pinSubmitted = false
        let stream: AsyncStream<String> = AsyncStream { continuation in
            masterHandle.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else { continuation.finish(); return }
                if let chunk = String(data: data, encoding: .utf8) {
                    continuation.yield(chunk)
                }
            }
            continuation.onTermination = { _ in
                masterHandle.readabilityHandler = nil
            }
        }

        for await chunk in stream {
            capturedOutput += chunk
            if !pinSubmitted, capturedOutput.contains("Enter PIN") {
                pinSubmitted = true
                let pin = await pinProvider()
                let toSend = pin + "\n"
                if let data = toSend.data(using: .utf8) {
                    try? masterHandle.write(contentsOf: data)
                }
            }
            if !process.isRunning { break }
        }

        process.waitUntilExit()
        masterHandle.readabilityHandler = nil

        if process.terminationStatus != 0 {
            throw DevicePairingError.pairFailed(
                capturedOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }
}
