//
//  BrowseView.swift
//  SideStoreVision
//
//  Browse tab. Loads the SideStore source feed and renders a grid of app
//  cards. visionOS-native styling — ornament toolbar, hover lift, glass
//  material; no UIKit.
//

import SwiftUI

struct BrowseView: View {
    @State private var fetcher = SourceFetcher()

    private let columns: [GridItem] = [
        GridItem(.adaptive(minimum: 320), spacing: 24)
    ]

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(fetcher.source?.name ?? "Browse")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await fetcher.load() }
                        } label: {
                            Label("Refresh", systemImage: "arrow.clockwise")
                        }
                        .disabled(fetcher.phase == .loading)
                    }
                }
        }
        .task {
            if fetcher.phase == .idle { await fetcher.load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch fetcher.phase {
        case .idle, .loading:
            ProgressView("Fetching \(fetcher.url.host() ?? "source")")
                .controlSize(.large)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message):
            ErrorState(message: message) {
                Task { await fetcher.load() }
            }

        case .loaded:
            if let apps = fetcher.source?.apps, !apps.isEmpty {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 24) {
                        ForEach(apps) { app in
                            AppCard(app: app)
                        }
                    }
                    .padding(32)
                }
            } else {
                ContentUnavailableView("No apps in feed",
                                       systemImage: "tray",
                                       description: Text("The source returned successfully but contained no apps."))
            }
        }
    }
}

private struct AppCard: View {
    let app: StoreApp

    var body: some View {
        HStack(spacing: 16) {
            AsyncImage(url: app.iconURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    Image(systemName: "app.dashed").foregroundStyle(.secondary)
                case .empty:
                    ProgressView()
                @unknown default:
                    Color.clear
                }
            }
            .frame(width: 76, height: 76)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(app.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                Text(app.developerName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let subtitle = app.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
                if let version = app.latestVersion?.version {
                    Text("v\(version)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .hoverEffect(.lift)
    }
}

private struct ErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Couldn't load source", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try again", action: retry)
                .buttonStyle(.borderedProminent)
        }
    }
}

#Preview(windowStyle: .automatic) {
    BrowseView()
}
