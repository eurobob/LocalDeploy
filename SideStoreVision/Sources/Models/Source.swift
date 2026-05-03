//
//  Source.swift
//  SideStoreVision
//
//  Minimal Codable mirror of the SideStore/AltStore source-feed schema
//  (apps-v2.json). This intentionally lives outside AltStoreCore for now —
//  the visionOS target ships standalone, no Core Data, no Roxas. When the
//  real AltStoreCore is wired in, this will be retired.
//

import Foundation

struct Source: Decodable, Identifiable {
    var version: Int
    var name: String
    var identifier: String
    var sourceURL: URL?
    var subtitle: String?
    var localizedDescription: String?
    var iconURL: URL?
    var headerImageURL: URL?
    var websiteURL: URL?
    var tintColor: String?
    var apps: [StoreApp]
    var newsItems: [NewsItem]
    var featuredAppBundleIDs: [String]?

    var id: String { identifier }

    private enum CodingKeys: String, CodingKey {
        case version
        case name
        case identifier
        case sourceURL
        case subtitle
        case localizedDescription = "description"
        case iconURL
        case headerImageURL = "headerURL"
        case websiteURL = "website"
        case tintColor
        case apps
        case news
        case featuredApps
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        name = try c.decode(String.self, forKey: .name)
        identifier = try c.decode(String.self, forKey: .identifier)
        sourceURL = try c.decodeIfPresent(URL.self, forKey: .sourceURL)
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        localizedDescription = try c.decodeIfPresent(String.self, forKey: .localizedDescription)
        iconURL = try c.decodeIfPresent(URL.self, forKey: .iconURL)
        headerImageURL = try c.decodeIfPresent(URL.self, forKey: .headerImageURL)
        websiteURL = try c.decodeIfPresent(URL.self, forKey: .websiteURL)
        tintColor = try c.decodeIfPresent(String.self, forKey: .tintColor)
        apps = try c.decodeIfPresent([StoreApp].self, forKey: .apps) ?? []
        newsItems = try c.decodeIfPresent([NewsItem].self, forKey: .news) ?? []
        featuredAppBundleIDs = try c.decodeIfPresent([String].self, forKey: .featuredApps)
    }
}

struct NewsItem: Decodable, Identifiable {
    var identifier: String
    var title: String
    var caption: String?
    var imageURL: URL?
    var date: Date?
    var appID: String?
    var url: URL?

    var id: String { identifier }

    private enum CodingKeys: String, CodingKey {
        case identifier
        case title
        case caption
        case imageURL
        case date
        case appID
        case url
    }
}
