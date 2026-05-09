//
//  AppInstall.swift
//  SideStoreVisionInstaller
//
//  Wraps `pymobiledevice3 apps install` for IPA push to lockdown's
//  `installation_proxy`. Streams the per-percent progress lines back to a
//  handler so the caller can render a progress bar.
//

import Foundation

enum AppInstallError: Error, CustomStringConvertible {
    case pymobiledevice3Missing
    case ipaMissing(URL)
    case nonZeroExit(Int32, String)
    case verificationFailed(String)

    var description: String {
        switch self {
        case .pymobiledevice3Missing:
            return "pymobiledevice3 not found on PATH. Install with `pip install pymobiledevice3`."
        case .ipaMissing(let url):
            return "IPA not found at \(url.path)"
        case .nonZeroExit(let code, let stderr):
            return "pymobiledevice3 exited \(code): \(stderr.isEmpty ? "(no stderr)" : stderr)"
        case .verificationFailed(let detail):
            return "device rejected the IPA — \(detail)"
        }
    }
}

enum AppInstall {
    static func push(ipa: URL, udid: String, onProgress: @escaping (Int) -> Void) throws {
        guard FileManager.default.fileExists(atPath: ipa.path) else {
            throw AppInstallError.ipaMissing(ipa)
        }
        guard let bin = ProcessRunner.locate("pymobiledevice3") else {
            throw AppInstallError.pymobiledevice3Missing
        }

        var stderrBuf = ""
        // pymobiledevice3 ≥ 7 dropped legacy `--udid` for visionOS / iOS 17+.
        // The new path is `--tunnel <UDID>`, which talks to a running
        // `pymobiledevice3 remote tunneld` daemon (start once with sudo).
        let exitCode = try ProcessRunner.stream(
            bin,
            arguments: ["apps", "install", ipa.path, "--tunnel", udid],
            onStdout: { _ in /* pymobiledevice3 logs to stderr */ },
            onStderr: { line in
                stderrBuf += line + "\n"
                if let pct = parsePercent(line) {
                    onProgress(pct)
                }
            }
        )

        // pymobiledevice3 routinely exits 0 on hard failures, just logging
        // an ERROR line to stderr and returning. So we DON'T trust the exit
        // code in isolation. We treat the run as failed if EITHER:
        //   - exit was non-zero, OR
        //   - any stderr line contains "ERROR" (case-insensitive), OR
        //   - we never saw an "INFO ... % Complete" progress line at all
        //     (real installs always emit progress percentages; their
        //     absence is a strong signal pmd3 didn't actually push).
        // This caught "Device not found", "Device is not connected",
        // "AttributeError", and the various other ways pmd3 flunks
        // silently on visionOS 26.x.
        let stderrLines = stderrBuf.split(whereSeparator: \.isNewline)
        let stderrSawError = stderrLines.contains { line in
            line.lowercased().contains("error")
        }
        let sawAnyProgress = stderrLines.contains { line in
            line.range(of: #"\d+%\s+Complete"#, options: .regularExpression) != nil
        }
        let silentFailure = exitCode == 0 && !sawAnyProgress

        if exitCode != 0 || stderrSawError || silentFailure {
            // Distinguish code-sig rejection (the most common end-user error)
            // from generic install errors so the caller can phrase the message.
            if stderrBuf.contains("ApplicationVerificationFailed") || stderrBuf.contains("0xe800801c") {
                throw AppInstallError.verificationFailed(
                    "the IPA isn't signed for this device or the cert was revoked"
                )
            }
            // pymobiledevice3 7.x device-not-found is a specific case worth
            // calling out — the recovery is to pin pmd3 or use a tunneld.
            let lowered = stderrBuf.lowercased()
            if lowered.contains("device not found")
                || lowered.contains("device is not connected") {
                throw AppInstallError.nonZeroExit(
                    exitCode == 0 ? -1 : exitCode,
                    "pymobiledevice3 couldn't reach the device through tunneld " +
                    "(\(stderrBuf.trimmingCharacters(in: .whitespacesAndNewlines))). " +
                    "Check `sudo pymobiledevice3 remote tunneld` is running AND has " +
                    "discovered the Vision Pro (it discovers via Bonjour, may take " +
                    "30-60s after start). The visionOS 26.x RemoteServices pair record " +
                    "may also need refreshing — `pymobiledevice3 remote pair --udid " +
                    udid + "` will redo it. If neither helps, install via Xcode → Window " +
                    "→ Devices and Simulators (⇧⌘2) as a fallback."
                )
            }
            if silentFailure {
                throw AppInstallError.nonZeroExit(
                    -1,
                    "pymobiledevice3 exited cleanly without any progress output — " +
                    "this is its usual silent-failure mode (was \"Installed\" before " +
                    "we caught it). The tunnel probably isn't established for " +
                    udid + ". Run `pymobiledevice3 remote browse` to confirm tunneld " +
                    "sees the device, or install via Xcode → Window → Devices and " +
                    "Simulators (⇧⌘2)."
                )
            }
            throw AppInstallError.nonZeroExit(
                exitCode == 0 ? -1 : exitCode,
                stderrBuf.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    /// pymobiledevice3 emits lines like
    ///   "INFO 50% Complete"
    /// during install. Pull the integer out (or return nil).
    private static func parsePercent(_ line: String) -> Int? {
        // Find a "<digits>% Complete" run anywhere in the line.
        guard let range = line.range(of: #"(\d+)%\s+Complete"#, options: .regularExpression) else {
            return nil
        }
        let match = String(line[range])
        let digits = match.prefix(while: { $0.isASCII && $0.isNumber })
        return Int(digits)
    }
}
