//
//  Subcommands.swift
//  SideStoreVisionInstaller
//
//  CLI subcommand wiring. The default subcommand is `install`, which runs
//  the full pair → install pipeline. `discover` and `pair` are exposed as
//  standalone commands for scripting and debugging.
//

import ArgumentParser
import Foundation

struct Discover: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "discover",
        abstract: "List Apple Vision Pros reachable via USB or Wi-Fi."
    )

    func run() async throws {
        let devices = try DeviceDiscovery.list()
        if devices.isEmpty {
            Output.warn("No devices found.")
            Output.info("Vision Pro must be on the same Wi-Fi network and have completed first-run setup.")
            return
        }
        for device in devices {
            let transports = device.transports.map(\.rawValue).joined(separator: " + ")
            Output.success("\(device.udid) (\(transports))")
        }
    }
}

struct Pair: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pair",
        abstract: "Pair the Vision Pro with this host over Wi-Fi (one-time setup)."
    )

    @Option(name: .long, help: "Target device UDID. If omitted, the only discovered device is used.")
    var udid: String?

    func run() async throws {
        let target = try await resolveDevice(udid: udid)

        let initialState = try DevicePairing.state(udid: target)
        if case .pairedOverUSB = initialState {
            Output.success("Already paired (USB).")
            return
        }
        if case .pairedOverNetwork = initialState {
            Output.success("Already paired (Wi-Fi).")
            return
        }

        Output.step("Put on the Vision Pro and open Settings → General → Remote Devices.")
        Output.info("Tap 'Pair Device' (or equivalent in your visionOS version).")
        Output.info("A 6-digit PIN will appear on the device.")

        try await DevicePairing.wirelessPair(udid: target) {
            await readPINFromStdin()
        }

        Output.success("Paired \(target).")
    }
}

struct Install: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "install",
        abstract: "Pair (if needed) and install a SideStoreVision IPA on the Vision Pro."
    )

    @Argument(help: "Path to a signed SideStoreVision IPA.")
    var ipa: String

    @Option(name: .long, help: "Target device UDID. If omitted, the only discovered device is used.")
    var udid: String?

    @Flag(name: .long, help: "Skip the pair step (assume the device is already paired).")
    var skipPair: Bool = false

    func run() async throws {
        let ipaURL = URL(fileURLWithPath: (ipa as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: ipaURL.path) else {
            throw AppInstallError.ipaMissing(ipaURL)
        }

        let target = try await resolveDevice(udid: udid)
        Output.success("Found Vision Pro: \(target)")

        if !skipPair {
            let initialState = try DevicePairing.state(udid: target)
            switch initialState {
            case .pairedOverUSB:
                Output.success("Pair status: USB ✓")
            case .pairedOverNetwork:
                Output.success("Pair status: Wi-Fi ✓")
            case .notPaired, .unknown:
                Output.step("Device is not paired. Starting wireless pair flow…")
                Output.info("Open Settings → General → Remote Devices on the Vision Pro and tap 'Pair Device'.")
                try await DevicePairing.wirelessPair(udid: target) {
                    await readPINFromStdin()
                }
                Output.success("Paired.")
            }
        }

        Output.step("Installing \(ipaURL.lastPathComponent)…")

        var lastReportedPct = -1
        try AppInstall.push(ipa: ipaURL, udid: target) { pct in
            // Render progress at most once per integer percent (and skip 0).
            guard pct > 0, pct != lastReportedPct else { return }
            lastReportedPct = pct
            Output.info("  \(pct)%")
        }

        Output.success("Installed. Open SideStoreVision from the Vision Pro Home View.")
        Output.info("It refreshes automatically; you don't need this installer again unless the cert is revoked.")
    }
}

// MARK: - Helpers shared by subcommands

func resolveDevice(udid: String?) async throws -> String {
    if let udid { return udid }
    let devices = try DeviceDiscovery.list()
    switch devices.count {
    case 0:
        throw ValidationError(
            "No Vision Pros found on USB or Wi-Fi. Confirm the device is on the same network and re-run."
        )
    case 1:
        return devices[0].udid
    default:
        let listing = devices.map { "  - \($0.udid)" }.joined(separator: "\n")
        throw ValidationError(
            "Multiple devices found; pass --udid to pick one:\n\(listing)"
        )
    }
}

func readPINFromStdin() async -> String {
    Output.plain("Enter the PIN shown on the Vision Pro: ")
    return readLine(strippingNewline: true) ?? ""
}
