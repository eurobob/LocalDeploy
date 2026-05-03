//
//  DeviceDiscovery.swift
//  SideStoreVisionInstaller
//
//  Lists Vision Pros reachable on this network/USB. Uses libimobiledevice's
//  `idevice_id -l` (USB) and `-n` (Wi-Fi) for now; later this can be
//  replaced with native Bonjour browsing of `_apple-mobdev2._tcp` to drop
//  the libimobiledevice dependency from the discovery step.
//

import Foundation

struct DiscoveredDevice: Equatable {
    enum Transport: String { case usb = "USB"; case network = "Wi-Fi" }
    let udid: String
    let transports: [Transport]
}

enum DeviceDiscoveryError: Error, CustomStringConvertible {
    case ideviceIdMissing

    var description: String {
        switch self {
        case .ideviceIdMissing:
            return "idevice_id not found on PATH. Install libimobiledevice (e.g. `brew install libimobiledevice`)."
        }
    }
}

enum DeviceDiscovery {
    static func list() throws -> [DiscoveredDevice] {
        guard let bin = ProcessRunner.locate("idevice_id") else {
            throw DeviceDiscoveryError.ideviceIdMissing
        }

        let usbResult = try ProcessRunner.run(bin, arguments: ["-l"])
        let netResult = try ProcessRunner.run(bin, arguments: ["-n"])

        let usb = parseUDIDs(from: usbResult.stdout)
        let net = parseUDIDs(from: netResult.stdout)

        var byUDID: [String: [DiscoveredDevice.Transport]] = [:]
        for udid in usb { byUDID[udid, default: []].append(.usb) }
        for udid in net { byUDID[udid, default: []].append(.network) }

        return byUDID.map { DiscoveredDevice(udid: $0.key, transports: $0.value) }
            .sorted { $0.udid < $1.udid }
    }

    private static func parseUDIDs(from text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}
