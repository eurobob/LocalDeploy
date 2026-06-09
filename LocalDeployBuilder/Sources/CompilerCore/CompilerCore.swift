import Foundation

private let compilerCoreBlockedExitCode: Int32 = 78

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
