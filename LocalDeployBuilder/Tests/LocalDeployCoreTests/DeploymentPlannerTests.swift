import XCTest
@testable import LocalDeployCore

final class DeploymentPlannerTests: XCTestCase {
    func testSignedIPAManifestCreatesInstallPlan() throws {
        let manifest = DeploymentManifest(
            app: AppDescriptor(
                displayName: "Field Lab",
                bundleIdentifier: "com.example.fieldlab"
            ),
            source: SourceDescriptor(
                origin: try XCTUnwrap(URL(string: "https://git.example.com/acme/fieldlab.git")),
                branch: "llm/scene-editor"
            ),
            deployment: DeploymentDescriptor(
                mode: .signedIPA,
                artifact: ArtifactDescriptor(
                    ipaURL: try XCTUnwrap(URL(string: "https://cdn.example.com/fieldlab.ipa")),
                    sha256: "abc123"
                )
            )
        )

        let plan = try DeploymentPlanner().makePlan(from: manifest)

        XCTAssertEqual(plan.app.displayName, "Field Lab")
        XCTAssertEqual(plan.source.branch, "llm/scene-editor")
        XCTAssertEqual(
            plan.action,
            .installSignedIPA(
                ArtifactDescriptor(
                    ipaURL: try XCTUnwrap(URL(string: "https://cdn.example.com/fieldlab.ipa")),
                    sha256: "abc123"
                )
            )
        )
    }

    func testRejectsNonVisionOSManifest() throws {
        let manifest = DeploymentManifest(
            app: AppDescriptor(
                displayName: "Phone Build",
                bundleIdentifier: "com.example.phone",
                platform: .iOS
            ),
            source: SourceDescriptor(
                origin: try XCTUnwrap(URL(string: "https://git.example.com/acme/phone.git")),
                branch: "main"
            ),
            deployment: DeploymentDescriptor(
                mode: .signedIPA,
                artifact: ArtifactDescriptor(
                    ipaURL: try XCTUnwrap(URL(string: "https://cdn.example.com/phone.ipa"))
                )
            )
        )

        XCTAssertThrowsError(try DeploymentPlanner().makePlan(from: manifest)) { error in
            XCTAssertEqual(error as? DeploymentValidationError, .unsupportedPlatform(.iOS))
        }
    }

    func testGithubManifestURLResolution() throws {
        let request = BranchManifestRequest(
            origin: try XCTUnwrap(URL(string: "https://github.com/example/spatial-notes.git")),
            branch: "feature/localdeploy",
            manifestPath: "Deploy/localdeploy.json"
        )

        let url = try ManifestURLResolver().manifestURL(for: request)

        XCTAssertEqual(
            url.absoluteString,
            "https://raw.githubusercontent.com/example/spatial-notes/feature/localdeploy/Deploy/localdeploy.json"
        )
    }

    func testCustomRawBaseURLResolution() throws {
        let request = BranchManifestRequest(
            origin: try XCTUnwrap(URL(string: "https://git.example.com/acme/fieldlab.git")),
            branch: "llm/render-pass",
            manifestPath: "deploy/localdeploy.json",
            rawContentBaseURL: try XCTUnwrap(URL(string: "https://git.example.com/acme/fieldlab/raw"))
        )

        let url = try ManifestURLResolver().manifestURL(for: request)

        XCTAssertEqual(
            url.absoluteString,
            "https://git.example.com/acme/fieldlab/raw/llm/render-pass/deploy/localdeploy.json"
        )
    }
}
