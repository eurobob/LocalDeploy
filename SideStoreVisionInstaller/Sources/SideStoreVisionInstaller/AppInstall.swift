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
        let exitCode = try ProcessRunner.stream(
            bin,
            arguments: ["apps", "install", ipa.path, "--udid", udid],
            onStdout: { _ in /* pymobiledevice3 logs to stderr */ },
            onStderr: { line in
                stderrBuf += line + "\n"
                if let pct = parsePercent(line) {
                    onProgress(pct)
                }
            }
        )

        if exitCode != 0 {
            // Distinguish code-sig rejection (the most common end-user error)
            // from generic install errors so the caller can phrase the message.
            if stderrBuf.contains("ApplicationVerificationFailed") || stderrBuf.contains("0xe800801c") {
                throw AppInstallError.verificationFailed(
                    "the IPA isn't signed for this device or the cert was revoked"
                )
            }
            throw AppInstallError.nonZeroExit(
                exitCode,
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
