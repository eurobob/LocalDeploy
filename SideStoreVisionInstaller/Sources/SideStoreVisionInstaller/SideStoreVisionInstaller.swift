//
//  main.swift
//  SideStoreVisionInstaller
//
//  Cross-platform-shaped Mac CLI that pairs an Apple Vision Pro over Wi-Fi
//  and pushes a signed SideStoreVision.ipa onto it. The actual transport
//  delegates to libimobiledevice (`idevicepair -w pair`) and pymobiledevice3
//  (`pymobiledevice3 apps install`). The IPA is currently expected to be
//  pre-signed; the Apple-ID auth + free-cert re-sign path will be wired in
//  a future iteration.
//

import ArgumentParser
import Foundation

@main
struct SideStoreVisionInstaller: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "sidestorevision-install",
        abstract: "Pair an Apple Vision Pro and install SideStoreVision over Wi-Fi.",
        subcommands: [Discover.self, Pair.self, Install.self],
        defaultSubcommand: Install.self
    )
}
