//
//  AppleAuth.swift
//  SideStoreVisionInstaller
//
//  Apple ID authentication via AltSign's ALTAppleAPI. Fetches anisette
//  data from a public anisette server (defaulting to SideStore's, which
//  is the same one SideStore-on-iOS uses), then drives the GSA SRP flow
//  through ALTAppleAPI.authenticate. Two-factor verification is forwarded
//  through the caller-supplied closure so the CLI can prompt on stdin.
//

import Foundation
import AltSign

struct AuthCredentials {
    var appleID: String
    var password: String
}

struct AuthResult {
    var account: ALTAccount
    var session: ALTAppleAPISession
}

enum AppleAuthError: Error, CustomStringConvertible {
    case anisetteFetchFailed(String)
    case anisetteDecodeFailed
    case authFailed(Error)
    case userCancelled
    case missingResult

    var description: String {
        switch self {
        case .anisetteFetchFailed(let m): return "couldn't reach anisette server: \(m)"
        case .anisetteDecodeFailed: return "anisette response wasn't valid JSON"
        case .authFailed(let e):
            // ALTAppleAPIError carries useful userInfo; surface it.
            return "authentication failed — \((e as NSError).localizedDescription)"
        case .userCancelled: return "user cancelled the verification prompt"
        case .missingResult: return "auth completed but returned no account/session"
        }
    }
}

/// Public anisette servers. SideStore's is the long-running default; alternates
/// can be used if the default is down or rate-limiting.
enum AnisetteServer {
    static let sideStoreDefault = URL(string: "https://ani.sidestore.io")!
}

enum AppleAuth {

    /// Default anisette server. Override with --anisette-url on the CLI.
    static var anisetteServer: URL = AnisetteServer.sideStoreDefault

    /// Hit the anisette server, parse its `[String: String]` body, and turn
    /// it into an ALTAnisetteData via the model's initWithJSON: convenience.
    static func fetchAnisette(from server: URL = anisetteServer) async throws -> ALTAnisetteData {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(from: server)
        } catch {
            throw AppleAuthError.anisetteFetchFailed(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AppleAuthError.anisetteFetchFailed("HTTP \(http.statusCode)")
        }
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw AppleAuthError.anisetteDecodeFailed
        }
        // ALTAnisetteData expects [String: String]; coerce defensively.
        let stringDict = json.compactMapValues { $0 as? String }
        guard let anisette = ALTAnisetteData(json: stringDict) else {
            throw AppleAuthError.anisetteDecodeFailed
        }
        return anisette
    }

    /// Run the GSA-SRP-based authentication. The verification handler is
    /// invoked when 2FA is required; it should produce the 6-digit code the
    /// user received on a trusted device, or return nil to cancel.
    static func authenticate(
        credentials: AuthCredentials,
        verificationCodeProvider: @escaping () async -> String?
    ) async throws -> AuthResult {
        let anisette = try await fetchAnisette()

        return try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.authenticate(
                appleID: credentials.appleID,
                password: credentials.password,
                anisetteData: anisette,
                verificationHandler: { codeCallback in
                    Task {
                        let code: String? = await verificationCodeProvider()
                        codeCallback(code)
                    }
                },
                completionHandler: { account, session, error in
                    if let error {
                        continuation.resume(throwing: AppleAuthError.authFailed(error))
                    } else if let account, let session {
                        continuation.resume(returning: AuthResult(account: account, session: session))
                    } else {
                        continuation.resume(throwing: AppleAuthError.missingResult)
                    }
                }
            )
        }
    }
}

// MARK: - Stdin prompts

enum AppleAuthPrompts {

    /// Read an Apple ID password from stdin without echoing characters.
    /// Falls back to a regular readLine() if the process is not attached to
    /// a tty (e.g. piped input in a script); hides the value in that case
    /// from anyone shoulder-surfing the terminal regardless.
    static func readPassword(prompt: String) -> String {
        Output.plain(prompt)
        if isatty(fileno(stdin)) != 0 {
            // C getpass() turns off echo on the controlling terminal.
            // Note: getpass is deprecated but still works on macOS; the
            // recommended successor (readpassphrase) is BSD-only.
            if let raw = getpass("") {
                return String(cString: raw)
            }
        }
        return readLine(strippingNewline: true) ?? ""
    }

    static func readVerificationCode() -> String? {
        Output.plain("A 6-digit verification code was sent to your trusted Apple devices.")
        Output.plain("Enter the code (or leave blank to cancel): ")
        let line = readLine(strippingNewline: true) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}
