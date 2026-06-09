import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

struct LocalDeployView: View {
    @StateObject private var viewModel = LocalDeployViewModel()
    @State private var isImportingArchive = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        isImportingArchive = true
                    } label: {
                        Label("Choose ZIP", systemImage: "archivebox")
                    }
                    .disabled(viewModel.archiveState == .loading)

                    archiveImportStatus
                }

                if let archive = viewModel.importedArchive {
                    Section("Build") {
                        ArchiveSummaryView(summary: archive)

                        OnDeviceBuildStatusView(
                            state: viewModel.onDeviceBuildState,
                            result: viewModel.onDeviceBuildResult
                        )
                    }
                }
            }
            .navigationTitle("LocalDeploy")
        }
        .fileImporter(
            isPresented: $isImportingArchive,
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                guard let url = urls.first else {
                    return
                }
                Task {
                    await viewModel.importRepositoryArchive(from: url)
                }
            case let .failure(error):
                viewModel.setArchiveImportFailure(error.localizedDescription)
            }
        }
    }

    @ViewBuilder
    private var archiveImportStatus: some View {
        switch viewModel.archiveState {
        case .idle:
            Text("No archive selected")
                .foregroundStyle(.secondary)
        case .loading:
            HStack(spacing: 12) {
                ProgressView()
                Text("Reading ZIP")
            }
        case .ready:
            if let archive = viewModel.importedArchive {
                Label(archive.originalFilename, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

}

private struct OnDeviceBuildStatusView: View {
    let state: OnDeviceBuildState
    let result: OnDeviceBuildResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch state {
            case .idle:
                Label("Build pending", systemImage: "hammer")
                    .foregroundStyle(.secondary)
            case .building:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Building on Vision Pro")
                }
            case .ready:
                if let result {
                    OnDeviceBuildResultView(result: result)
                }
            case let .failed(message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }
}

private struct OnDeviceBuildResultView: View {
    let result: OnDeviceBuildResult
    @State private var copiedBuildOutput = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Label(result.status.displayName, systemImage: result.status.systemImage)
                    .font(.headline)
                    .foregroundStyle(result.status.tint)

                Spacer()

                Button {
                    Clipboard.copy(result.copyText)
                    copiedBuildOutput = true
                } label: {
                    Label(
                        copiedBuildOutput ? "Copied" : "Copy Build Output",
                        systemImage: copiedBuildOutput ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)
            }

            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                GridRow {
                    Text("Target").foregroundStyle(.secondary)
                    Text(result.targetName)
                        .textSelection(.enabled)
                }

                GridRow {
                    Text("Bundle").foregroundStyle(.secondary)
                    Text(result.bundleIdentifier)
                        .textSelection(.enabled)
                }

                GridRow {
                    Text("Output").foregroundStyle(.secondary)
                    Text(result.buildDirectory.path)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(result.stages) { stage in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: stage.state.systemImage)
                            .foregroundStyle(stage.state.tint)
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(stage.title)
                                .font(.subheadline.weight(.semibold))
                            Text(stage.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }
}

private enum Clipboard {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
    }
}

private struct ArchiveSummaryView: View {
    let summary: ImportedArchiveSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Repository ZIP imported", systemImage: "archivebox.fill")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow {
                    Text("File").foregroundStyle(.secondary)
                    Text(summary.originalFilename)
                        .textSelection(.enabled)
                }

                GridRow {
                    Text("Size").foregroundStyle(.secondary)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(summary.sizeBytes), countStyle: .file))
                }

                GridRow {
                    Text("Entries").foregroundStyle(.secondary)
                    Text("\(summary.entryCount)")
                }
            }

            ProjectSummaryList(projects: summary.projects)
        }
    }
}

private struct ProjectSummaryList: View {
    let projects: [ImportedProjectSummary]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Xcode projects")
                .font(.headline)

            if projects.isEmpty {
                Text("No .xcodeproj found")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(projects, id: \.relativePath) { project in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(project.relativePath)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)

                        ForEach(project.targets, id: \.name) { target in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(target.name)
                                    .font(.subheadline.weight(.semibold))
                                Text(target.bundleIdentifier)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                Text("visionOS \(target.deploymentTarget) · \(target.swiftSourceCount) Swift files")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

private extension OnDeviceBuildStatus {
    var displayName: String {
        switch self {
        case .succeeded:
            "On-device build complete"
        case .blocked:
            "On-device build blocked"
        case .failed:
            "On-device build failed"
        }
    }

    var systemImage: String {
        switch self {
        case .succeeded:
            "checkmark.circle.fill"
        case .blocked:
            "exclamationmark.triangle.fill"
        case .failed:
            "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .succeeded:
            .green
        case .blocked:
            .orange
        case .failed:
            .red
        }
    }
}

private extension OnDeviceBuildResult {
    var copyText: String {
        var lines = [
            "LocalDeploy build output",
            "Started: \(ISO8601DateFormatter().string(from: startedAt))",
            "Status: \(status.displayName)",
            "Project: \(projectName)",
            "Target: \(targetName)",
            "Bundle: \(bundleIdentifier)",
            "Build directory: \(buildDirectory.path)",
            "App bundle: \(appBundleURL.path)",
            "IPA: \(ipaURL?.path ?? "<none>")",
            "",
            "Stages:"
        ]

        for stage in stages {
            lines.append("")
            lines.append("[\(stage.state.copyLabel)] \(stage.title)")
            lines.append(stage.detail)
        }

        return lines.joined(separator: "\n")
    }
}

private extension OnDeviceBuildStageState {
    var copyLabel: String {
        switch self {
        case .succeeded:
            "ok"
        case .blocked:
            "blocked"
        case .failed:
            "failed"
        }
    }

    var systemImage: String {
        switch self {
        case .succeeded:
            "checkmark.circle.fill"
        case .blocked:
            "exclamationmark.triangle.fill"
        case .failed:
            "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .succeeded:
            .green
        case .blocked:
            .orange
        case .failed:
            .red
        }
    }
}

#Preview {
    LocalDeployView()
}
