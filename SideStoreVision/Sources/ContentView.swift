//
//  ContentView.swift
//  SideStoreVision
//
//  Placeholder root view while the visionOS UI is built out. Each tab will
//  eventually wire into AltStoreCore once that framework is shared into this
//  target.
//

import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            BrowseView()
                .tabItem { Label("Browse", systemImage: "square.grid.2x2") }

            PlaceholderTab(title: "My Apps", systemImage: "app.badge",
                           subtitle: "Installed apps and 7-day refresh status.")
                .tabItem { Label("My Apps", systemImage: "app.badge") }

            PlaceholderTab(title: "Sources", systemImage: "list.bullet.rectangle",
                           subtitle: "Trusted source feeds.")
                .tabItem { Label("Sources", systemImage: "list.bullet.rectangle") }

            PlaceholderTab(title: "Settings", systemImage: "gearshape",
                           subtitle: "Account, tunnel, diagnostics.")
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

private struct PlaceholderTab: View {
    let title: String
    let systemImage: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.largeTitle.weight(.semibold))
            Text(subtitle)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview(windowStyle: .automatic) {
    ContentView()
}
