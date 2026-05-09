//
//  SigningPipeline.swift
//  SideStoreVisionInstaller
//
//  End-to-end IPA signing pipeline using AltSign:
//    1. Pick a team for the authenticated account.
//    2. Register the Vision Pro UDID with that team's dev portal.
//    3. Fetch (or create) an Apple Development certificate for the team.
//    4. Register an App ID for the bundle identifier of the IPA we're
//       about to sign (skipped if it already exists).
//    5. Fetch a provisioning profile for that App ID + visionOS device type.
//    6. Run ALTSigner against an unzipped .app bundle, embedding the new
//       profile and re-signing nested code items.
//    7. Repackage as an IPA on disk.
//
//  Async/await wraps over AltSign's completion-handler API so the CLI's
//  `install` command reads as a flat sequence of `try await` calls.
//

import Foundation
import AltSign

struct SignedIPA {
    var url: URL
    var bundleIdentifier: String
}

enum SigningError: Error, CustomStringConvertible {
    case noTeams
    case unzipFailed(String)
    case noAppBundle
    case missingInfoPlist
    case missingBundleIdentifier
    case fetchTeamsFailed(Error)
    case registerDeviceFailed(Error)
    case fetchCertificatesFailed(Error)
    case createCertificateFailed(Error)
    case fetchAppIDsFailed(Error)
    case createAppIDFailed(Error)
    case fetchProfileFailed(Error)
    case signingFailed(Error)
    case repackageFailed(String)

    var description: String {
        switch self {
        case .noTeams:
            return "no Apple Developer teams found for this Apple ID"
        case .unzipFailed(let m): return "unzip failed: \(m)"
        case .noAppBundle: return "no .app bundle found inside Payload/"
        case .missingInfoPlist: return "Info.plist missing from the .app"
        case .missingBundleIdentifier: return "Info.plist has no CFBundleIdentifier"
        case .fetchTeamsFailed(let e):
            return "couldn't fetch teams: \((e as NSError).localizedDescription)"
        case .registerDeviceFailed(let e):
            return "couldn't register Vision Pro UDID with the dev portal: \((e as NSError).localizedDescription)"
        case .fetchCertificatesFailed(let e):
            return "couldn't fetch certificates: \((e as NSError).localizedDescription)"
        case .createCertificateFailed(let e):
            return "couldn't create a development certificate: \((e as NSError).localizedDescription)"
        case .fetchAppIDsFailed(let e):
            return "couldn't fetch App IDs: \((e as NSError).localizedDescription)"
        case .createAppIDFailed(let e):
            return "couldn't create App ID: \((e as NSError).localizedDescription)"
        case .fetchProfileFailed(let e):
            return "couldn't fetch provisioning profile: \((e as NSError).localizedDescription)"
        case .signingFailed(let e):
            return "ALTSigner failed: \((e as NSError).localizedDescription)"
        case .repackageFailed(let m): return "couldn't re-zip into an IPA: \(m)"
        }
    }
}

enum SigningPipeline {

    /// Drive the entire pipeline. Caller has already authenticated
    /// (`auth`) and discovered the device (`device`). `inputIPA` is unsigned
    /// or signed-by-a-different-team; we replace its profile + signature
    /// with one issued for the caller's account/cert + the target device.
    static func signForInstall(
        inputIPA: URL,
        device udid: String,
        deviceName: String,
        auth: AuthResult
    ) async throws -> SignedIPA {

        Output.step("Picking a team for \(auth.account.appleID)…")
        let team = try await pickTeam(account: auth.account, session: auth.session)
        Output.info("  team: \(team.name) (\(team.identifier), type=\(teamTypeLabel(team.type)))")

        Output.step("Registering Vision Pro UDID \(udid) with the dev portal…")
        try await registerDeviceIfNeeded(
            name: deviceName,
            identifier: udid,
            team: team,
            session: auth.session
        )

        Output.step("Ensuring development certificate exists…")
        let certificate = try await fetchOrCreateCertificate(team: team, session: auth.session)
        Output.info("  cert: \(certificate.name) (serial=\(certificate.serialNumber))")

        let work = try makeWorkDir()
        defer { try? FileManager.default.removeItem(at: work) }

        Output.step("Unpacking IPA…")
        try unzip(ipa: inputIPA, into: work)
        let appBundle = try locateAppBundle(in: work)
        let bundleID = try readBundleIdentifier(at: appBundle)
        Output.info("  bundle id: \(bundleID)")

        Output.step("Registering App ID \(bundleID) (or reusing existing)…")
        let appID = try await fetchOrCreateAppID(
            name: appBundle.deletingPathExtension().lastPathComponent,
            bundleIdentifier: bundleID,
            team: team,
            session: auth.session
        )

        Output.step("Fetching provisioning profile for App ID + visionOS…")
        let profile = try await fetchProvisioningProfile(
            appID: appID,
            team: team,
            session: auth.session
        )

        Output.step("Running ALTSigner over the .app bundle…")
        try await sign(appBundle: appBundle, team: team, certificate: certificate, profiles: [profile])

        Output.step("Repackaging as an IPA…")
        let outIPA = inputIPA
            .deletingPathExtension()
            .appendingPathExtension("signed.ipa")
        try? FileManager.default.removeItem(at: outIPA)
        try repackage(workDir: work, into: outIPA)

        return SignedIPA(url: outIPA, bundleIdentifier: bundleID)
    }

    // MARK: - team / device / cert / appID / profile

    private static func pickTeam(account: ALTAccount, session: ALTAppleAPISession) async throws -> ALTTeam {
        let teams: [ALTTeam] = try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchTeams(for: account, session: session) { teams, error in
                if let error { continuation.resume(throwing: SigningError.fetchTeamsFailed(error)); return }
                continuation.resume(returning: teams ?? [])
            }
        }
        guard let team = teams.first else { throw SigningError.noTeams }
        // Prefer paid teams (which have active provisioning profiles for any
        // bundle ID via the wildcard) over free-team if both exist.
        return teams.first(where: { $0.type == .organization || $0.type == .individual }) ?? team
    }

    private static func registerDeviceIfNeeded(
        name: String,
        identifier: String,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws {
        // Apple's dev portal API for fetchDevices doesn't reliably return
        // Vision Pros when filtering by `.all` (the historical bitmask only
        // covered iPhone+iPad+AppleTV). Rather than pre-checking, just try
        // the register call and treat "already registered" (3006) as success
        // — this is the standard idempotent-registration pattern.
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                ALTAppleAPI.shared.registerDevice(
                    name: name,
                    identifier: identifier,
                    type: ALTDeviceType.visionpro,
                    team: team,
                    session: session
                ) { _, error in
                    if let error { continuation.resume(throwing: error); return }
                    continuation.resume()
                }
            }
            Output.info("  registered.")
        } catch let error as NSError {
            if error.domain == ALTAppleAPIErrorDomain,
               error.code == ALTAppleAPIError.deviceAlreadyRegistered.rawValue
            {
                Output.info("  already registered (via Xcode/AC2 from a prior session).")
                return
            }
            throw SigningError.registerDeviceFailed(error)
        }
    }

    private static func fetchOrCreateCertificate(
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> ALTCertificate {
        let existing = try await fetchCertificates(team: team, session: session)
        // ALTSigner requires a cert with a usable private key; existing
        // certs returned by the API don't carry the private key, so we
        // mint a new one. The Apple Developer portal silently reuses /
        // rotates certs for free Apple ID accounts.
        if let cert = existing.first(where: { $0.privateKey != nil }) {
            return cert
        }

        let machineName = "SideStoreVisionInstaller (\(Host.current().localizedName ?? "Mac"))"
        do {
            return try await createCertificate(
                machineName: machineName,
                team: team,
                session: session
            )
        } catch let error as SigningError where isCertQuotaConflict(error) {
            // Apple's per-user iOS Development cert quota is small (~2-3),
            // and we burn one every time we sign. Old certs from previous
            // installer runs accumulate. When we hit the quota (7460), revoke
            // every cert this installer previously minted and try once more.
            // We deliberately only revoke our own — Xcode-issued or other
            // tooling's certs are left alone (matched by machine name prefix).
            let toRevoke = existing.filter { isOurCert($0) }
            Output.info("    cert quota hit; revoking \(toRevoke.count) prior installer cert(s) and retrying")
            for cert in toRevoke {
                try await revokeCertificate(cert, team: team, session: session)
            }
            return try await createCertificate(
                machineName: machineName,
                team: team,
                session: session
            )
        }
    }

    private static func fetchCertificates(
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> [ALTCertificate] {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchCertificates(for: team, session: session) { certs, error in
                if let error {
                    continuation.resume(throwing: SigningError.fetchCertificatesFailed(error))
                    return
                }
                continuation.resume(returning: certs ?? [])
            }
        }
    }

    private static func createCertificate(
        machineName: String,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> ALTCertificate {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.addCertificate(machineName: machineName, to: team, session: session) { cert, error in
                if let error {
                    continuation.resume(throwing: SigningError.createCertificateFailed(error))
                    return
                }
                guard let cert else {
                    continuation.resume(throwing: SigningError.createCertificateFailed(
                        NSError(domain: "SideStoreVisionInstaller", code: -1)
                    ))
                    return
                }
                continuation.resume(returning: cert)
            }
        }
    }

    private static func revokeCertificate(
        _ certificate: ALTCertificate,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ALTAppleAPI.shared.revoke(certificate, for: team, session: session) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                continuation.resume(returning: ())
            }
        }
    }

    /// True if the given cert was minted by a prior run of this installer
    /// (recognised by the machineName prefix we set on creation).
    private static func isOurCert(_ cert: ALTCertificate) -> Bool {
        cert.machineName?.hasPrefix("SideStoreVisionInstaller") ?? false
    }

    /// Apple returns resultCode 7460 when the per-user dev-cert quota is
    /// hit. The error gets wrapped twice (SigningError → ALTUnderlying), so
    /// we walk the chain to find the underlying code.
    private static func isCertQuotaConflict(_ error: SigningError) -> Bool {
        guard case .createCertificateFailed(let inner) = error else { return false }
        let nsError = inner as NSError
        if nsError.domain == ALTUnderlyingAppleAPIErrorDomain && nsError.code == 7460 {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == ALTUnderlyingAppleAPIErrorDomain,
           underlying.code == 7460 {
            return true
        }
        return false
    }

    private static func fetchOrCreateAppID(
        name: String,
        bundleIdentifier: String,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> ALTAppID {
        let existing: [ALTAppID] = try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchAppIDs(for: team, session: session) { appIDs, error in
                if let error { continuation.resume(throwing: SigningError.fetchAppIDsFailed(error)); return }
                continuation.resume(returning: appIDs ?? [])
            }
        }
        if let appID = existing.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            return appID
        }
        return try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.addAppID(
                withName: name,
                bundleIdentifier: bundleIdentifier,
                team: team,
                session: session
            ) { appID, error in
                if let error { continuation.resume(throwing: SigningError.createAppIDFailed(error)); return }
                guard let appID else {
                    continuation.resume(throwing: SigningError.createAppIDFailed(
                        NSError(domain: "SideStoreVisionInstaller", code: -1)
                    ))
                    return
                }
                continuation.resume(returning: appID)
            }
        }
    }

    private static func fetchProvisioningProfile(
        appID: ALTAppID,
        team: ALTTeam,
        session: ALTAppleAPISession
    ) async throws -> ALTProvisioningProfile {
        try await withCheckedThrowingContinuation { continuation in
            ALTAppleAPI.shared.fetchProvisioningProfile(
                for: appID,
                deviceType: ALTDeviceType.visionpro,
                team: team,
                session: session
            ) { profile, error in
                if let error { continuation.resume(throwing: SigningError.fetchProfileFailed(error)); return }
                guard let profile else {
                    continuation.resume(throwing: SigningError.fetchProfileFailed(
                        NSError(domain: "SideStoreVisionInstaller", code: -1)
                    ))
                    return
                }
                continuation.resume(returning: profile)
            }
        }
    }

    private static func sign(
        appBundle: URL,
        team: ALTTeam,
        certificate: ALTCertificate,
        profiles: [ALTProvisioningProfile]
    ) async throws {
        let signer = ALTSigner(team: team, certificate: certificate)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            _ = signer.signApp(at: appBundle, provisioningProfiles: profiles) { success, error in
                if let error { continuation.resume(throwing: SigningError.signingFailed(error)); return }
                if !success {
                    continuation.resume(throwing: SigningError.signingFailed(
                        NSError(domain: "ALTSigner", code: -1, userInfo: [
                            NSLocalizedDescriptionKey: "signApp returned success=false without an error"
                        ])
                    ))
                    return
                }
                continuation.resume()
            }
        }
    }

    // MARK: - filesystem helpers

    private static func makeWorkDir() throws -> URL {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ssv-sign-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        return tmp
    }

    private static func unzip(ipa: URL, into dir: URL) throws {
        guard let unzip = ProcessRunner.locate("unzip") else {
            throw SigningError.unzipFailed("unzip not on PATH")
        }
        let result = try ProcessRunner.run(unzip, arguments: ["-q", ipa.path, "-d", dir.path])
        if result.exitCode != 0 {
            throw SigningError.unzipFailed(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func locateAppBundle(in workDir: URL) throws -> URL {
        let payload = workDir.appendingPathComponent("Payload")
        let contents = (try? FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
        guard let app = contents.first(where: { $0.pathExtension == "app" }) else {
            throw SigningError.noAppBundle
        }
        return app
    }

    private static func readBundleIdentifier(at appBundle: URL) throws -> String {
        let plistURL = appBundle.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: plistURL) else { throw SigningError.missingInfoPlist }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String
        else {
            throw SigningError.missingBundleIdentifier
        }
        return bundleID
    }

    private static func repackage(workDir: URL, into outputIPA: URL) throws {
        guard let zip = ProcessRunner.locate("zip") else {
            throw SigningError.repackageFailed("zip not on PATH")
        }
        let result = try ProcessRunner.run(
            zip,
            arguments: ["-qr", outputIPA.path, "Payload"],
            currentDirectory: workDir
        )
        if result.exitCode != 0 {
            throw SigningError.repackageFailed(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func teamTypeLabel(_ type: ALTTeamType) -> String {
        switch type {
        case .free: return "free Apple ID"
        case .individual: return "individual paid"
        case .organization: return "organization"
        case .unknown: fallthrough
        @unknown default: return "unknown"
        }
    }
}
