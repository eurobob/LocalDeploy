//
//  StoreApp.swift
//  SideStoreVision
//
//  Minimal Codable mirror of an app entry in apps-v2.json. Decodes both
//  the legacy single-version layout and the v2 release-channels layout to
//  surface the latest installable version for the Browse view.
//

import Foundation

struct StoreApp: Decodable, Identifiable {
    var name: String
    var bundleIdentifier: String
    var developerName: String
    var subtitle: String?
    var localizedDescription: String
    var iconURL: URL
    var tintColor: String?
    var category: String?
    var screenshotURLs: [URL]
    var latestVersion: AppVersion?

    var id: String { bundleIdentifier }

    private enum CodingKeys: String, CodingKey {
        case name
        case bundleIdentifier
        case developerName
        case subtitle
        case localizedDescription
        case iconURL
        case tintColor
        case category
        case screenshotURLs
        case screenshots
        // legacy single-version fields
        case version
        case versionDate
        case versionDescription
        case downloadURL
        case size
        // v2
        case versions
        case releaseChannels
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        developerName = try c.decode(String.self, forKey: .developerName)
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        localizedDescription = try c.decodeIfPresent(String.self, forKey: .localizedDescription) ?? ""
        iconURL = try c.decode(URL.self, forKey: .iconURL)
        tintColor = try c.decodeIfPresent(String.self, forKey: .tintColor)
        category = try c.decodeIfPresent(String.self, forKey: .category)

        // Screenshots can be a flat array of URLs (legacy) or a nested device-keyed object.
        if let urls = try? c.decode([URL].self, forKey: .screenshotURLs) {
            screenshotURLs = urls
        } else if let nested = try? c.decode(NestedScreenshots.self, forKey: .screenshots) {
            screenshotURLs = nested.allURLs
        } else {
            screenshotURLs = []
        }

        latestVersion = Self.decodeLatestVersion(container: c)
    }

    private static func decodeLatestVersion(container c: KeyedDecodingContainer<CodingKeys>) -> AppVersion? {
        if let channels = try? c.decodeIfPresent([ReleaseChannel].self, forKey: .releaseChannels) {
            for channel in channels where channel.track.lowercased() == "stable" {
                if let first = channel.releases.first { return first }
            }
            if let first = channels.first?.releases.first { return first }
        }
        if let versions = try? c.decodeIfPresent([AppVersion].self, forKey: .versions) {
            return versions.first
        }
        if let v = try? c.decodeIfPresent(String.self, forKey: .version),
           let downloadURL = try? c.decodeIfPresent(URL.self, forKey: .downloadURL)
        {
            let date = (try? c.decodeIfPresent(Date.self, forKey: .versionDate)) ?? nil
            let description = (try? c.decodeIfPresent(String.self, forKey: .versionDescription)) ?? nil
            let size = (try? c.decodeIfPresent(Int64.self, forKey: .size)) ?? nil
            return AppVersion(version: v, buildVersion: nil, date: date, localizedDescription: description, downloadURL: downloadURL, size: size)
        }
        return nil
    }
}

struct AppVersion: Decodable {
    var version: String
    var buildVersion: String?
    var date: Date?
    var localizedDescription: String?
    var downloadURL: URL
    var size: Int64?
}

struct ReleaseChannel: Decodable {
    var track: String
    var releases: [AppVersion]

    private enum CodingKeys: String, CodingKey {
        case track
        case releases
    }
}

private struct NestedScreenshots: Decodable {
    var iphone: [Screenshot]?
    var ipad: [Screenshot]?

    var allURLs: [URL] {
        (iphone ?? []).map(\.imageURL) + (ipad ?? []).map(\.imageURL)
    }
}

private struct Screenshot: Decodable {
    var imageURL: URL
}
